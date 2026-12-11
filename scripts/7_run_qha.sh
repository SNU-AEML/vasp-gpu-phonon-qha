#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Step 7. Quasi-harmonic approximation with phonopy-qha: Gibbs free energy, volume, bulk modulus,
# thermal expansion and heat capacity as functions of temperature (optionally at a pressure).
#
# Usage:  TMAX=1300 bash scripts/7_run_qha.sh                  # zero pressure -> qha/P_0/
#         TMAX=1300 PRESSURES="0 1 2 5" bash scripts/7_run_qha.sh   # GPa -> qha/P_0, qha/P_1, ...
# Needs e-v.dat and qha_order.txt from 6_make_ev.py. TMAX must be below the TMAX used in step 5.
set -u
TMAX=${TMAX:-1300}
[ -f e-v.dat ] && [ -f qha_order.txt ] || { echo "ERROR: run 6_make_ev.py first"; exit 1; }
ROOT=$(pwd)
mapfile -t TP < <(sed "s#^#$ROOT/#" qha_order.txt)
for p in ${PRESSURES:-0}; do
    wd=qha/P_$p; mkdir -p "$wd"
    ( cd "$wd" && phonopy-qha --tmax="$TMAX" --pressure="$p" "$ROOT/e-v.dat" "${TP[@]}" > qha.out 2>&1 )
    if [ -f "$wd/gibbs-temperature.dat" ]; then echo "[ok  ] P = $p GPa -> $wd/"; else echo "[FAIL] P = $p GPa, see $wd/qha.out"; fi
done
