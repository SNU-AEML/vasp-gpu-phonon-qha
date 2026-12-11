#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Progress of the whole pipeline, one line per volume.
shopt -s nullglob
printf "%-10s %-10s %-14s %-11s %-8s\n" volume relaxed displacements FORCE_SETS thermal
for v in vol_*/; do
    v=${v%/}; ph=$v/ph
    grep -q "reached required accuracy" "$v/OUTCAR" 2>/dev/null && r=yes || r=no
    total=0; done_n=0
    for d in "$ph"/disp-*/; do
        total=$((total+1))
        tail -c 300 "$d/vasprun.xml" 2>/dev/null | grep -q "</modeling>" && done_n=$((done_n+1))
    done
    [ -f "$ph/FORCE_SETS" ] && fs=yes || fs=no
    [ -f "$ph/thermal_properties.yaml" ] && tp=yes || tp=no
    printf "%-10s %-10s %-14s %-11s %-8s\n" "$v" "$r" "$done_n/$total" "$fs" "$tp"
done
