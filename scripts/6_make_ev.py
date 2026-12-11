#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Step 6. Energy-volume table (e-v.dat) for phonopy-qha from the fixed-volume relaxations.

    python 6_make_ev.py            # reads vol_*/OUTCAR and vol_*/CONTCAR, writes e-v.dat and qha_order.txt

Energy: last "free  energy   TOTEN" of each OUTCAR (eV per cell).
Volume: from CONTCAR (OUTCAR prints the volume with two decimals only).
Only volumes that also have ph/thermal_properties.yaml are written, in order of increasing volume;
qha_order.txt lists the matching thermal_properties.yaml files in the same order.
"""
import re
import sys
from pathlib import Path

from ase.io import read


def last_toten(outcar):
    e = None
    with open(outcar, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            if "free  energy   TOTEN" in line:
                e = float(line.split()[-2])
    return e


def main():
    rows = []
    for d in sorted(Path(".").glob("vol_*")):
        if not d.is_dir():
            continue
        tp = d / "ph" / "thermal_properties.yaml"
        outcar, contcar = d / "OUTCAR", d / "CONTCAR"
        if not (tp.is_file() and outcar.is_file() and contcar.is_file()):
            print(f"[skip] {d}: needs OUTCAR, CONTCAR and ph/thermal_properties.yaml")
            continue
        text = outcar.read_text(encoding="utf-8", errors="replace")
        if "reached required accuracy" not in text:
            print(f"[skip] {d}: relaxation not converged")
            continue
        e = last_toten(outcar)
        v = read(str(contcar), format="vasp").get_volume()
        rows.append((v, e, str(tp)))
    if len(rows) < 5:
        print(f"[ERROR] {len(rows)} usable volume(s); phonopy-qha needs at least 5")
        sys.exit(1)
    rows.sort()
    with open("e-v.dat", "w", encoding="utf-8") as f:
        f.write("#   cell volume (A^3)   energy (eV)\n")
        for v, e, _ in rows:
            f.write(f"{v:16.6f} {e:18.8f}\n")
    with open("qha_order.txt", "w", encoding="utf-8") as f:
        for _, _, tp in rows:
            f.write(tp + "\n")
    print(f"[DONE] e-v.dat with {len(rows)} volumes; thermal_properties order in qha_order.txt")


if __name__ == "__main__":
    main()
