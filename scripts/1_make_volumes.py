#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Step 1. Volume-scaled copies of a relaxed cell for a quasi-harmonic (QHA) phonon calculation.

    python 1_make_volumes.py POSCAR                       # vol_0.90 ... vol_1.10 in steps of 0.02
    python 1_make_volumes.py POSCAR --scales 0.94 0.96 0.98 1.00 1.02 1.04 1.06

The scale is V/V0: the lattice vectors are multiplied by scale**(1/3) and the fractional coordinates are kept.
KPOINTS and POTCAR found next to the input structure are copied into every folder.
"""
import argparse
import shutil
from pathlib import Path

from ase.io import read, write

DEFAULT = [round(0.90 + 0.02 * i, 2) for i in range(11)]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("poscar", help="relaxed structure (POSCAR/CONTCAR)")
    ap.add_argument("--scales", nargs="+", type=float, default=DEFAULT, help="volume ratios V/V0")
    args = ap.parse_args()

    atoms = read(args.poscar)
    v0 = atoms.get_volume()
    src = Path(args.poscar).resolve().parent
    for s in args.scales:
        d = Path(f"vol_{s:.2f}")
        d.mkdir(exist_ok=True)
        a = atoms.copy()
        a.set_cell(atoms.cell[:] * s ** (1.0 / 3.0), scale_atoms=True)
        write(str(d / "POSCAR"), a, format="vasp", direct=True)
        for name in ("KPOINTS", "POTCAR"):
            if (src / name).is_file() and not (d / name).exists():
                shutil.copy(src / name, d / name)
        print(f"{d}: V = {a.get_volume():.3f} A^3  (V/V0 = {a.get_volume() / v0:.4f})")


if __name__ == "__main__":
    main()
