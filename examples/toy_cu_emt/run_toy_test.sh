#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Runs the whole phonon + QHA pipeline on fcc Cu with a stand-in for VASP (ASE EMT forces), without a GPU.
# It checks that the scripts, phonopy and the file layout work together on this machine. About one minute.
#
# Usage:  bash examples/toy_cu_emt/run_toy_test.sh [work-folder]      (needs python3 with ase and phonopy)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd); SCR=$(cd "$HERE/../../scripts" && pwd)
WORK=${1:-toy_work}; PY=${PYTHON:-python3}
rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"

# structure: fcc Cu conventional cell (4 atoms), lattice constant of the EMT potential
$PY - <<'PYEND'
from ase.build import bulk
from ase.io import write
write("POSCAR", bulk("Cu", "fcc", a=3.59, cubic=True), format="vasp", direct=True)
PYEND
printf 'toy\n0\nGamma\n1 1 1\n' > KPOINTS; echo "toy POTCAR placeholder" > POTCAR
echo "SYSTEM = toy" > INCAR_gpu; echo "SYSTEM = toy" > INCAR_disp

# stand-ins: "mpirun ... <binary>" just runs the binary; the "binary" is fake_vasp.py
printf '#!/bin/bash\nexec "${@: -1}"\n' > fake_mpirun.sh
printf '#!/bin/bash\nexec %s "%s/fake_vasp.py"\n' "$PY" "$HERE" > fake_vasp.sh
chmod +x fake_mpirun.sh fake_vasp.sh

echo "== 1. volumes";        $PY "$SCR/1_make_volumes.py" POSCAR --scales 0.94 0.96 0.98 1.00 1.02 1.04 1.06
echo "== 2. relaxations";    for v in vol_*/; do ( cd "$v" && ../fake_vasp.sh ); done     # stand-in for 2_relax_volumes.sh
echo "== 3. displacements";  DIM="2 2 2" bash "$SCR/3_make_displacements.sh"
echo "== 4. forces";         GPUS="0" OMP=1 VASP="$PWD/fake_vasp.sh" MPIRUN="$PWD/fake_mpirun.sh" bash "$SCR/4_run_displacements.sh" | tail -3
echo "== 5. phonons";        MESH="8 8 8" TMAX=1000 bash "$SCR/5_collect_phonons.sh"
echo "== status";            bash "$SCR/status.sh"
echo "== 6. e-v";            $PY "$SCR/6_make_ev.py"
echo "== 7. QHA";            TMAX=800 bash "$SCR/7_run_qha.sh"
echo "== result (T, G) at the end of qha/P_0/gibbs-temperature.dat"; tail -2 qha/P_0/gibbs-temperature.dat
echo "TOY TEST PASSED"
