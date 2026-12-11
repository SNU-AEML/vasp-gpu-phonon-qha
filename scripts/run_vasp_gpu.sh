#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
#
# Run many VASP calculation folders across several GPUs
# (JOBS_PER_GPU jobs per GPU, one MPI rank per folder).
# - Run it in the directory that holds the calculation folders. Without arguments it runs every disp-*/ folder
#   (e.g. phonon finite-displacement calculations).
#     DRY=1 bash run_vasp_gpu.sh                                  # only print the GPU/core plan and the folder count
#     nohup bash run_vasp_gpu.sh > run.log 2>&1 &                   # all disp-*/ folders
#     nohup bash run_vasp_gpu.sh calc_01 calc_02 > run.log 2>&1 &   # explicit folders (relative paths)
# - Each folder needs INCAR, POSCAR, KPOINTS and POTCAR (POTCAR is licensed with VASP and is not in this repository).
# - A folder whose vasprun.xml ends with </modeling> is treated as finished and skipped.
# - [CAUTION] After each calculation CHG, CHGCAR and WAVECAR are deleted to save disk space.
#   Edit the rm line in worker() if you need them.
# - Each GPU gets OMP physical cores of its own NUMA node, without overlap (nvidia-smi topo -m, taskset).
# - Progress log: vasp_gpu_progress.log, lock file: .vasp_gpu.lock, per-folder in-progress marker: .claimed
# - Settings (environment variables or edit below): VASP (binary path), GPUS (e.g. GPUS="0 1 2 3"), JOBS_PER_GPU, OMP, MPIRUN.
# - Build flags and INCAR notes are at the end of this file.
set -u

VASP=${VASP:-$HOME/vasp.6.5.1/bin/vasp_std}
MPIRUN=${MPIRUN:-mpirun}
read -r -a GPUS <<< "${GPUS:-0 1 2 3 4 5}"
JOBS_PER_GPU=${JOBS_PER_GPU:-1}
OMP=${OMP:-8}  # OpenMP threads per job

export OMP_NUM_THREADS=$OMP OMP_PROC_BIND=close OMP_STACKSIZE=2048m
export OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1
ROOT=$(pwd)
LOG=$ROOT/vasp_gpu_progress.log
LOCK=$ROOT/.vasp_gpu.lock

# folders to run
if [ $# -gt 0 ]; then DIRS=("$@"); else DIRS=(disp-*/); fi
DIRS=("${DIRS[@]%/}")

# ---- give each GPU non-overlapping physical cores of its own NUMA node ----------
declare -A NEXT                         # next free core position per NUMA node
numa_of_gpu(){                          # 'NUMA Affinity' column of nvidia-smi topo
  nvidia-smi topo -m 2>/dev/null | awk -v g="GPU$1" '
    NR==1 { for (i=1;i<=NF;i++) if ($i=="NUMA") col=i-1 }     # position of "NUMA Affinity"
    $1==g { n=$(NF-1); if (n ~ /^[0-9]+$/) print n; else print 0; exit }'
}
phys_cores_of_node(){                   # first sibling of each hyper-thread pair = physical core
  local c list
  list=$(cat /sys/devices/system/node/node$1/cpulist)
  for c in $(echo "$list" | tr ',' '\n' | awk -F- '{ if (NF==2) for(i=$1;i<=$2;i++) print i; else print $1 }'); do
    first=$(cut -d, -f1 /sys/devices/system/cpu/cpu$c/topology/thread_siblings_list | cut -d- -f1)
    [ "$first" = "$c" ] && echo "$c"
  done
}
declare -A SLOT_CORES
for g in "${GPUS[@]}"; do
  node=$(numa_of_gpu "$g"); node=${node:-0}
  mapfile -t pc < <(phys_cores_of_node "$node")
  for ((s=0; s<JOBS_PER_GPU; s++)); do
    i=${NEXT[$node]:-0}
    SLOT_CORES[$g.$s]=$(IFS=,; echo "${pc[*]:$i:$OMP}")
    NEXT[$node]=$((i + OMP))
    [ $((i + OMP)) -gt ${#pc[@]} ] && echo "[warn] NUMA$node has only ${#pc[@]} physical cores, fewer than requested. Lower OMP" >&2
    echo "GPU$g slot$s -> NUMA$node cores ${SLOT_CORES[$g.$s]}"
  done
done

# ---- fetch one job (lock so that two workers never take the same folder) --------
done_ok(){ tail -c 300 "$1/vasprun.xml" 2>/dev/null | grep -q "</modeling>"; }
next_job(){
  ( flock -x 9
    for d in "${DIRS[@]}"; do
      [ -e "$d/.claimed" ] && continue
      done_ok "$d" && continue
      touch "$d/.claimed"; echo "$d"; exit 0
    done ) 9>"$LOCK"
}

# ---- worker: one GPU slot keeps pulling jobs until none are left ----------------
worker(){
  local g=$1 s=$2 cores=${SLOT_CORES[$1.$2]} d t0
  while d=$(next_job) && [ -n "$d" ]; do
    t0=$(date +%s)
    ( cd "$ROOT/$d" || exit 1
      CUDA_VISIBLE_DEVICES=$g taskset -c "$cores" \
      $MPIRUN -np 1 --bind-to none \
        --mca pml ob1 --mca btl self,vader --mca btl_vader_single_copy_mechanism none \
        -x CUDA_VISIBLE_DEVICES -x OMP_NUM_THREADS -x OMP_PROC_BIND -x OMP_STACKSIZE \
        -x OPENBLAS_NUM_THREADS -x MKL_NUM_THREADS \
        "$VASP" > out 2>&1
      rm -f CHG CHGCAR WAVECAR .claimed )
    if done_ok "$ROOT/$d"; then st=DONE; else st=FAIL; fi
    echo "[$(date '+%F %T')] GPU$g.$s $st $d ($(( $(date +%s) - t0 )) s)" | tee -a "$LOG"
  done
}

[ "${DRY:-0}" = 1 ] && { echo "DRY: ${#DIRS[@]} folders (including finished ones)"; exit 0; }
rm -f "${DIRS[@]/%//.claimed}" 2>/dev/null      # clear markers left by an interrupted run
echo "[$(date '+%F %T')] start: ${#DIRS[@]} folders, GPUs ${GPUS[*]}, $JOBS_PER_GPU job(s) per GPU, OMP $OMP" | tee -a "$LOG"
for g in "${GPUS[@]}"; do
  for ((s=0; s<JOBS_PER_GPU; s++)); do worker "$g" "$s" & sleep 2; done
done
wait
echo "[$(date '+%F %T')] all done" | tee -a "$LOG"

# =============================================================================
#  Build (the speed comes from the build, not from this script)
#   VASP 6.5.1 + NVIDIA HPC SDK 25.3, based on arch/makefile.include.nvhpc_omp_acc
#     FC  = mpif90 -acc -gpu=cc90,cuda12.8 -mp        # cc90 = H100/H200
#     CPP_OPTIONS += -D_OPENMP -DACC_OFFLOAD -DNVCUDA -DUSENCCL
#     LLIBS = -cudalib=cublas,cusolver,cufft,nccl -cuda
#  INCAR: NCORE = 1 (required for the GPU build), a large NSIM (16-32, see README benchmark), KPAR <= number of ranks
# =============================================================================
