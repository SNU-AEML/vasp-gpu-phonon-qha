#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Stand-in for VASP in the toy test: reads POSCAR, computes energy and forces with the ASE EMT potential
(fcc Cu) and writes just enough of OUTCAR, CONTCAR and vasprun.xml for the pipeline scripts and phonopy.
It is NOT a DFT calculation; it only lets the workflow be exercised on any computer."""
import shutil

from ase.calculators.emt import EMT
from ase.io import read

atoms = read("POSCAR", format="vasp")
atoms.calc = EMT()
energy = atoms.get_potential_energy()
forces = atoms.get_forces()

shutil.copy("POSCAR", "CONTCAR")
with open("OUTCAR", "w") as f:
    f.write(f"  volume of cell : {atoms.get_volume():12.2f}\n")
    f.write(f"  free  energy   TOTEN  = {energy:18.8f} eV\n")
    f.write(" reached required accuracy - stopping structural energy minimisation\n")
    f.write(" General timing and accounting informations for this job:\n")
    f.write("                         Elapsed time (sec):        1.000\n")
with open("vasprun.xml", "w") as f:
    f.write('<?xml version="1.0" encoding="ISO-8859-1"?>\n<modeling>\n')
    f.write(' <generator>\n  <i name="program" type="string">vasp </i>\n  <i name="version" type="string">6.5.1  </i>\n </generator>\n')
    f.write(' <calculation>\n  <structure>\n   <crystal>\n    <varray name="basis" >\n')
    for v in atoms.cell[:]:
        f.write(f"     <v> {v[0]:16.8f} {v[1]:16.8f} {v[2]:16.8f} </v>\n")
    f.write('    </varray>\n   </crystal>\n   <varray name="positions" >\n')
    for x, y, z in atoms.get_scaled_positions():
        f.write(f"    <v> {x:16.8f} {y:16.8f} {z:16.8f} </v>\n")
    f.write('   </varray>\n  </structure>\n  <varray name="forces" >\n')
    for fx, fy, fz in forces:
        f.write(f"   <v> {fx:16.8f} {fy:16.8f} {fz:16.8f} </v>\n")
    f.write('  </varray>\n  <energy>\n')
    f.write(f'   <i name="e_fr_energy"> {energy:18.8f} </i>\n   <i name="e_wo_entrp"> {energy:18.8f} </i>\n   <i name="e_0_energy"> {energy:18.8f} </i>\n')
    f.write('  </energy>\n </calculation>\n</modeling>\n')
