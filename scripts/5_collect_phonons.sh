#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Step 5. Force sets and thermal properties for every volume whose displacements are all finished.
#   phonopy-init --vasp -f disp-*/vasprun.xml  -> FORCE_SETS          (phonopy 4 command names)
#   phonopy-load --mesh ... -t --tmax ...      -> thermal_properties.yaml
#
# Usage:  MESH="10 10 10" TMAX=1500 bash scripts/5_collect_phonons.sh
# Settings: MESH (q-point mesh, default "10 10 10"), TMAX (K, default 1500; must exceed the highest temperature
#   wanted from the QHA step), TSTEP (K, default 10). Set REDO=1 to recompute volumes that are already done.
set -u
MESH=${MESH:-"10 10 10"}; TMAX=${TMAX:-1500}; TSTEP=${TSTEP:-10}
shopt -s nullglob
for v in vol_*/; do
    v=${v%/}; ph=$v/ph
    [ -f "$ph/phonopy_disp.yaml" ] || { echo "[skip] $v: no displacements"; continue; }
    total=0; done_n=0
    for d in "$ph"/disp-*/; do
        total=$((total+1))
        tail -c 300 "$d/vasprun.xml" 2>/dev/null | grep -q "</modeling>" && done_n=$((done_n+1))
    done
    if [ "$done_n" -lt "$total" ] || [ "$total" -eq 0 ]; then echo "[wait] $v: $done_n / $total displacements finished"; continue; fi
    if [ -f "$ph/thermal_properties.yaml" ] && [ "${REDO:-0}" != 1 ]; then echo "[done] $v: thermal_properties.yaml exists"; continue; fi
    ( cd "$ph" || exit 1
      phonopy-init --vasp -f disp-*/vasprun.xml > force_sets.log 2>&1 || { echo "[FAIL] $v: see $ph/force_sets.log"; exit 1; }
      phonopy-load --mesh $MESH -t --tmax "$TMAX" --tstep "$TSTEP" > thermal.log 2>&1 || { echo "[FAIL] $v: see $ph/thermal.log"; exit 1; }
      [ -f thermal_properties.yaml ] && echo "[ok  ] $v: FORCE_SETS and thermal_properties.yaml ($total displacements)" )
done
