# Phonon and quasi-harmonic (QHA) pipeline with VASP on multiple GPUs

A finite-displacement phonon calculation of a large, low-symmetry cell needs thousands of independent
single-point force calculations: 6 x (number of atoms) displacements, repeated for every volume of a quasi-harmonic
calculation. This repository is the pipeline we built to push such workloads through a set of NVIDIA H200 GPUs
without a batch scheduler, from the relaxed structure to Gibbs free energies:

```
relaxed cell
   │ 1_make_volumes.py          vol_0.90 … vol_1.10      (V/V0)
   ▼
fixed-volume relaxations        2_relax_volumes.sh        one per GPU, continued from CONTCAR until converged
   ▼
displaced supercells            3_make_displacements.sh   phonopy; one folder per displacement
   ▼
forces (VASP single points)     4_run_displacements.sh    one per GPU, lock-based queue, skip-if-finished
   ▼
force constants, thermal props  5_collect_phonons.sh      FORCE_SETS, thermal_properties.yaml per volume
   ▼
E(V) + F_vib(V, T)              6_make_ev.py, 7_run_qha.sh   phonopy-qha: G(T, P), V(T), bulk modulus, C_p
```

It was developed on NVIDIA H200 GPUs provided by the "Advanced GPU Utilization Support Program"
(Ministry of Science and ICT, Korea).

## Scale it was used at

| Cell | Displacements per volume | Volumes | Force calculations |
|---|---|---|---|
| 110-atom oxide | 660 | 11 (V/V0 = 0.90 to 1.10) | 7,260 |
| 188-atom oxide | 1,128 | 7 | 7,896 |

- The 7,260 calculations of the 110-atom cell ran on 6 GPUs, one calculation per GPU, between 29 August and
  4 September 2026. One single point of this cell takes about 3 minutes on one H200 (183 s with 8 OpenMP threads).
- In total 15,180 displacement calculations of oxide cells were produced this way; they are part of the oxide
  dataset registered on KISTI DataON.
- Because finished folders are skipped and unfinished ones are picked up again, the queue survives notebook
  restarts and can be extended while it runs (new volumes are added as their relaxations finish).

## Requirements

- VASP 6 GPU build (OpenACC) and Open MPI; one MPI rank and one GPU per calculation
- [phonopy](https://phonopy.github.io/phonopy/) 4 (commands `phonopy-init`, `phonopy-load`, `phonopy-qha`;
  production runs used 4.3, the toy test was run with 4.14), ASE
- INCAR files of your own (see below), KPOINTS and POTCAR

## Usage

Work folder: the relaxed structure plus `KPOINTS`, `POTCAR`, `INCAR_gpu` (relaxation) and `INCAR_disp` (forces).

```bash
python scripts/1_make_volumes.py POSCAR                                   # vol_0.90 ... vol_1.10
GPUS="0 1 2 3 4 5" nohup bash scripts/2_relax_volumes.sh > relax.log 2>&1 &
DIM="1 1 1" bash scripts/3_make_displacements.sh                          # repeat as relaxations converge
DRY=1 GPUS="0 1 2 3 4 5" bash scripts/4_run_displacements.sh              # show the GPU/core plan
GPUS="0 1 2 3 4 5" nohup bash scripts/4_run_displacements.sh > disp.log 2>&1 &
bash scripts/status.sh                                                    # progress per volume
MESH="10 10 10" TMAX=1500 bash scripts/5_collect_phonons.sh
python scripts/6_make_ev.py
TMAX=1300 PRESSURES="0 1 2" bash scripts/7_run_qha.sh                     # qha/P_0, qha/P_1, qha/P_2
```

| Script | Notes |
|---|---|
| `1_make_volumes.py` | isotropic scaling by V/V0; copies KPOINTS and POTCAR into each folder |
| `2_relax_volumes.sh` | wraps `run_vasp_gpu_relax.sh`: one worker per GPU, convergence check, up to `CYCLES` continuations from CONTCAR |
| `3_make_displacements.sh` | only for volumes whose relaxation converged; `DIM` is the phonopy supercell (the cell itself for large cells) |
| `4_run_displacements.sh` | wraps `run_vasp_gpu.sh`: NUMA-aware core pinning, `flock` queue, `.claimed` markers, deletes CHG/CHGCAR/WAVECAR after each run |
| `5_collect_phonons.sh` | only for volumes whose displacements are all finished |
| `6_make_ev.py` | energy from the last `free energy TOTEN`, volume from CONTCAR (OUTCAR prints two decimals only) |
| `7_run_qha.sh` | one folder per pressure |
| `status.sh` | one line per volume: relaxed, displacements done/total, FORCE_SETS, thermal properties |

### INCAR settings we used

| Stage | Settings |
|---|---|
| Fixed-volume relaxation (`INCAR_gpu`) | `IBRION = 2`, `ISIF = 2`, `POTIM = 0.2`, `NSW = 300`, `EDIFF = 1E-7`, `EDIFFG = -1E-3` |
| Displacement forces (`INCAR_disp`) | `IBRION = -1`, `NSW = 0`, `EDIFF = 1E-8`, `PREC = Accurate`, `LWAVE = .FALSE.`, `LCHARG = .FALSE.` |
| Both (GPU build) | `NCORE = 1`, `NSIM = 32`; identical `ENCUT`, `PREC`, `LREAL` and k-points in every folder |

## Test without VASP

```bash
bash examples/toy_cu_emt/run_toy_test.sh
```

runs steps 1 and 3 to 7 on fcc Cu in about a minute, with a stand-in that returns forces from the ASE EMT potential
instead of VASP (`fake_vasp.py`). It exercises the real launcher, the phonopy calls and the file layout, and ends
with `TOY TEST PASSED`. It is a workflow test, not a physical result.

## What has been tested

- The toy test above passes (phonopy 4.14, ASE 3.30): volumes, displacements, the multi-GPU launcher with a
  stand-in binary, force sets, thermal properties, E-V table and QHA.
- `2_relax_volumes.sh` was run with a stand-in that converges on the second call (the continuation cycle works).
- `1_make_volumes.py` and the energy/volume reader of `6_make_ev.py` reproduce the volumes and energies of our
  production calculations of the 110-atom cell.
- `run_vasp_gpu.sh` and `run_vasp_gpu_relax.sh` are the launchers of our production runs; the numbered scripts are
  thin wrappers that replace the hand-written loops we used originally.

## Related repositories

- `vasp-gpu-h200-kubeflow`: building and running VASP 6 on H200 GPUs in a Kubeflow notebook cloud (environment, benchmark)
- `nequip-finetune-lammps-md`: MLIP fine-tuning, refinement cycle and LAMMPS MD

## Not included

VASP, POTCAR files and our production INCAR files are not part of this repository. The calculation inputs of the
released data are in the DataON dataset.

## Acknowledgment

This research was supported by the "Advanced GPU Utilization Support Program" funded by the Government of the
Republic of Korea (Ministry of Science and ICT).

## License

Apache License 2.0 (see `LICENSE` and `NOTICE`).
