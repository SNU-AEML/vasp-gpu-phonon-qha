#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Step 3. Finite displacements for every relaxed volume.
# For each vol_*/ whose relaxation converged: vol_X/ph/ gets the relaxed structure, phonopy writes the displaced
# supercells, and one calculation folder disp-NNN/ is made per displacement.
#
# Usage:  DIM="1 1 1" bash scripts/3_make_displacements.sh            (all vol_*/ folders)
#         bash scripts/3_make_displacements.sh vol_1.00 vol_1.02       (selected folders)
# Needs:  INCAR_disp (single-point INCAR for the forces) in the current folder; KPOINTS and POTCAR in each vol_*/ folder.
# DIM is the phonopy supercell (default "1 1 1": the cell itself, for cells that are already large).
# A folder that already has ph/phonopy_disp.yaml is left untouched, so the script can be repeated as
# relaxations finish.
set -u
DIM=${DIM:-"1 1 1"}
[ -f INCAR_disp ] || { echo "ERROR: INCAR_disp not found in $(pwd)"; exit 1; }
if [ $# -gt 0 ]; then VOLS=("$@"); else VOLS=(vol_*/); fi
VOLS=("${VOLS[@]%/}")
ROOT=$(pwd)

for v in "${VOLS[@]}"; do
    [ -d "$v" ] || { echo "[skip] $v: no such folder"; continue; }
    if [ -f "$v/ph/phonopy_disp.yaml" ]; then echo "[skip] $v: displacements already made"; continue; fi
    if ! grep -q "reached required accuracy" "$v/OUTCAR" 2>/dev/null; then echo "[wait] $v: relaxation not converged yet"; continue; fi
    mkdir -p "$v/ph"
    cp "$v/CONTCAR" "$v/ph/POSCAR"
    ( cd "$v/ph" || exit 1
      phonopy-init --vasp -d --dim="$DIM" > disp_gen.log 2>&1 || { echo "[FAIL] $v: phonopy-init failed, see $v/ph/disp_gen.log"; exit 1; }
      n=0
      for f in POSCAR-[0-9]*; do
          [ -f "$f" ] || continue
          d=disp-${f#POSCAR-}; mkdir -p "$d"
          cp "$f" "$d/POSCAR"
          cp "$ROOT/INCAR_disp" "$d/INCAR"
          cp "$ROOT/$v/KPOINTS" "$d/KPOINTS"
          ln -sf "$ROOT/$v/POTCAR" "$d/POTCAR"
          n=$((n+1))
      done
      echo "[done] $v: $n displacement folders" )
done
