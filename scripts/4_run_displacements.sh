#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Step 4. Run every displacement calculation, one per GPU at a time.
# Finished folders (vasprun.xml ends with </modeling>) are skipped, so the command can be repeated at any time,
# for example after more volumes have been relaxed and displaced.
#
# Usage:  DRY=1 GPUS="0 1 2 3 4 5" bash scripts/4_run_displacements.sh     # show the plan
#         GPUS="0 1 2 3 4 5" nohup bash scripts/4_run_displacements.sh > disp.log 2>&1 &
# Settings are those of run_vasp_gpu.sh: GPUS, OMP (threads per job, default 8), JOBS_PER_GPU, VASP, MPIRUN.
HERE=$(cd "$(dirname "$0")" && pwd)
shopt -s nullglob
DIRS=(vol_*/ph/disp-*/)
[ ${#DIRS[@]} -gt 0 ] || { echo "ERROR: no vol_*/ph/disp-*/ folder here (run 3_make_displacements.sh first)"; exit 1; }
exec bash "$HERE/run_vasp_gpu.sh" "${DIRS[@]}"
