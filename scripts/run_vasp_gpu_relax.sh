#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# =====================================================================
# GPU relaxation queue runner
# 1 worker per GPU + NUMA auto-bind (numactl) + flock dynamic queue
# + MPS/oversubscription guards + done/failed bookkeeping
#
# - gpu_all.txt : list of calculation folders (one per line, relative to the folder holding this file)
# - Each folder needs POSCAR, KPOINTS and POTCAR (POTCAR is licensed with VASP and is not in this repository)
# - INCAR: keep one in each folder, or put INCAR_gpu next to this script to use the same INCAR everywhere
#   [CAUTION] if INCAR_gpu exists it overwrites the INCAR of every calculation folder
# - Convergence is judged by 'reached required accuracy' in OUTCAR
# - [CAUTION] if a folder has a non-empty CONTCAR, POSCAR is overwritten with it and the run continues from there
# - [CAUTION] CHG, CHGCAR and WAVECAR are deleted after every calculation (disk space)
# - Result lists: queue_done.txt / queue_failed.txt / queue_notconverged.txt, remaining queue: queue_remaining.txt
#
# Usage (in the folder that holds gpu_all.txt):
#   echo quit | nvidia-cuda-mps-control      # stop MPS if it is running
#   pkill -f run_vasp_gpu_relax; pkill -f vasp_std   # stop old workers/runs (also stops your other VASP runs!)
#   rm -f queue_remaining.txt queue.lock     # remove leftovers of a previous queue (important)
#   export VASP_GPU_CMD="mpirun -np 1 --bind-to none --map-by slot \
#       --mca pml ob1 --mca btl self --mca btl_vader_single_copy_mechanism none \
#       $HOME/vasp.6.5.1/bin/vasp_std"
#   for i in 0 1 2 3 4 5; do
#       nohup bash run_vasp_gpu_relax.sh $i > log_gpu_worker_$i.log 2>&1 &
#   done
#
# OpenMP thread test (optional):  env NTH=4 bash run_vasp_gpu_relax.sh $i   (default 1)
# More than one job per GPU (MPS) only with the MPS daemon running and ALLOW_OVERSUBSCRIBE=1.
# =====================================================================
set -u

WID=${1:?Usage: bash run_vasp_gpu_relax.sh <gpu_id>}
ROOT=$(pwd)

[ -f "$ROOT/gpu_all.txt" ] || { echo "ERROR: run this in the folder that holds gpu_all.txt (gpu_all.txt not found)"; exit 1; }

NGPU=$(nvidia-smi -L 2>/dev/null | wc -l)
[ "$NGPU" -ge 1 ] || { echo "ERROR: no GPU found by nvidia-smi"; exit 1; }

# ---- oversubscription guard: worker ids 0..NGPU-1 only ----
if [ "$WID" -ge "$NGPU" ] && [ "${ALLOW_OVERSUBSCRIBE:-0}" != "1" ]; then
    echo "ERROR: WID=$WID but only ${NGPU} GPU(s). Start workers 0..$((NGPU-1)) only."
    echo "       (more than one job per GPU needs the MPS daemon and ALLOW_OVERSUBSCRIBE=1)"
    exit 2
fi
GPU=$(( WID % NGPU ))

# ---- MPS guard: refuse to start while the MPS daemon is running ----
if pgrep -f "nvidia-cuda-mps" >/dev/null 2>&1 && [ "${ALLOW_OVERSUBSCRIBE:-0}" != "1" ]; then
    echo "ERROR: MPS (nvidia-cuda-mps-*) is running. Stop it first:"
    echo "  echo quit | nvidia-cuda-mps-control"
    exit 3
fi

# ---- pin to one GPU ----
export CUDA_VISIBLE_DEVICES=$GPU
export ACC_DEVICE_NUM=0
export ACC_DEVICE_TYPE=nvidia

# ---- CPU threads: default 1; try NTH=2/4/8 (see the README benchmark) ----
NTH=${NTH:-1}
export OMP_NUM_THREADS=$NTH
export OMP_STACKSIZE=${OMP_STACKSIZE:-512m}
export MKL_NUM_THREADS=$NTH
export OPENBLAS_NUM_THREADS=1

# ---- UCX settings for stability ----
export UCX_MEMTYPE_CACHE=n
export UCX_RNDV_THRESH=1024

# ---- detect the NUMA node of the GPU -> bind CPU and memory to the same socket ----
NUMA_NODE=-1
BUSID=$(nvidia-smi --query-gpu=pci.bus_id --format=csv,noheader -i "$GPU" 2>/dev/null | tr -d ' ')
if [ -n "$BUSID" ]; then
    SYSID=$(echo "${BUSID:4}" | tr 'A-Z' 'a-z')   # 00000000:1B:00.0 -> 0000:1b:00.0
    NUMA_NODE=$(cat "/sys/bus/pci/devices/${SYSID}/numa_node" 2>/dev/null || echo -1)
fi
if [ "$NUMA_NODE" -lt 0 ]; then
    # if sysfs gives no answer, split GPUs evenly over the nodes (e.g. 6 GPUs / 2 nodes -> 0-2:0, 3-5:1)
    NNODES=$(numactl --hardware 2>/dev/null | awk '/^available:/{print $2}')
    NNODES=${NNODES:-1}
    [ "$NNODES" -gt 1 ] && NUMA_NODE=$(( GPU * NNODES / NGPU ))
fi
NUMACTL=""
if [ "$NUMA_NODE" -ge 0 ] && command -v numactl >/dev/null 2>&1; then
    NUMACTL="numactl --cpunodebind=$NUMA_NODE --membind=$NUMA_NODE"
fi
echo "[worker $WID] GPU=$GPU  NUMA=$NUMA_NODE  OMP=$NTH  bind='${NUMACTL:-none}'"

VASP_GPU_CMD=${VASP_GPU_CMD:-"mpirun -np 1 --bind-to none --map-by slot --mca pml ob1 --mca btl self --mca btl_vader_single_copy_mechanism none $HOME/vasp.6.5.1/bin/vasp_std"}

# ---- shared dynamic queue (flock): initialised from gpu_all.txt if missing ----
QUEUE="$ROOT/queue_remaining.txt"
LOCK="$ROOT/queue.lock"
( flock -x 9
  [ -f "$QUEUE" ] || cp "$ROOT/gpu_all.txt" "$QUEUE"
) 9>"$LOCK"

next_job() {
    ( flock -x 9
      head -n1 "$QUEUE" 2>/dev/null | tr -d '\r'
      sed -i '1d' "$QUEUE" 2>/dev/null
    ) 9>"$LOCK"
}

while :; do
    dir=$(next_job)
    [ -z "$dir" ] && break
    cd "$ROOT/$dir" || { echo "[missing] $dir"; cd "$ROOT"; continue; }

    # skip if already converged
    if grep -q "reached required accuracy" OUTCAR 2>/dev/null; then
        echo "[done ] $dir"; cd "$ROOT"; continue
    fi

    # refresh INCAR + continue a partial run
    [ -f "$ROOT/INCAR_gpu" ] && cp "$ROOT/INCAR_gpu" INCAR
    [ -s CONTCAR ] && { cp CONTCAR POSCAR; echo "[resume] $dir"; }

    echo "[run  ] $dir  (GPU $GPU / w$WID / NUMA $NUMA_NODE / $(date '+%m-%d %H:%M'))"
    # </dev/null : keep mpirun from swallowing stdin (the queue list)
    $NUMACTL $VASP_GPU_CMD < /dev/null > vasp.out 2>&1
    rc=$?

    if [ "$rc" -ne 0 ]; then
        echo "[FAIL ] $dir (exit=$rc)"
        echo "$dir" >> "$ROOT/queue_failed.txt"
    elif grep -q "reached required accuracy" OUTCAR 2>/dev/null; then
        echo "[ok   ] $dir"
        echo "$dir" >> "$ROOT/queue_done.txt"
    else
        echo "[CHECK] $dir not converged (a rerun continues from CONTCAR)"
        echo "$dir" >> "$ROOT/queue_notconverged.txt"
    fi

    # save disk space
    rm -f CHG CHGCAR WAVECAR
    cd "$ROOT"
done
echo "worker $WID finished $(date)"
