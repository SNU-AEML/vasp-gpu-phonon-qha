#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Step 2. Relax the atoms in every vol_*/ folder at fixed volume, one calculation per GPU.
# A relaxation that stops before convergence is continued from its CONTCAR in the next cycle.
#
# Usage (in the folder that holds vol_*/ and INCAR_gpu):
#   GPUS="0 1 2 3 4 5" CYCLES=6 nohup bash scripts/2_relax_volumes.sh > relax.log 2>&1 &
# Needs: INCAR_gpu (relaxation INCAR, copied into every folder), and POSCAR/KPOINTS/POTCAR in each vol_*/ folder.
#   Fixed-volume relaxation: ISIF = 2 (atoms only) with IBRION = 2 and a tight EDIFFG (we used -1E-3).
# Settings: GPUS (GPU indices = worker ids), CYCLES (maximum number of continuation cycles),
#   VASP_GPU_CMD (see run_vasp_gpu_relax.sh), NTH (OpenMP threads per job, default 1).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
read -r -a G <<< "${GPUS:-0}"
CYCLES=${CYCLES:-6}

ls -d vol_*/ 2>/dev/null | sed 's#/$##' > gpu_all.txt
[ -s gpu_all.txt ] || { echo "ERROR: no vol_*/ folder here"; exit 1; }
rm -f queue_done.txt queue_failed.txt

for c in $(seq 1 "$CYCLES"); do
    rm -f queue_remaining.txt queue.lock queue_notconverged.txt
    echo "[$(date '+%F %T')] cycle $c: $(wc -l < gpu_all.txt) folder(s) on GPUs ${G[*]}"
    for g in "${G[@]}"; do
        bash "$HERE/run_vasp_gpu_relax.sh" "$g" > "log_relax_gpu${g}_cycle${c}.log" 2>&1 &
    done
    wait
    [ -s queue_notconverged.txt ] || break
    sort -u queue_notconverged.txt > gpu_all.txt
done

echo "[$(date '+%F %T')] relaxation finished"
echo "  converged     : $(sort -u queue_done.txt 2>/dev/null | wc -l)"
echo "  not converged : $( [ -s queue_notconverged.txt ] && sort -u queue_notconverged.txt | tr '\n' ' ' || echo 0)"
echo "  failed        : $( [ -s queue_failed.txt ] && sort -u queue_failed.txt | tr '\n' ' ' || echo 0)"
