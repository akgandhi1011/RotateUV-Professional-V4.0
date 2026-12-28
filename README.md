# RotateUV AutoSeam 4.0.0 — Consolidated source repository

**Purpose:** A single reproducible GitHub source repository that builds
`RotateUV_AutoSeam.exe` for the existing **Unfold UV** 3ds Max tool.

**Build status:** Linux/g++ source and offline test validation can be run
independently. The GitHub workflow compiles the final **Windows x64** EXE
with MSVC and performs a separate smoke test of that exact binary.

## What 4.0.0 changes

* Consolidates the V3.8.5 C++ seam planner and the audited quality-gate corpus.
* Fixes incomplete/ambiguous GitHub workflow staging and adds a self-contained
  Windows-binary smoke test, including malformed OBJ rejection.
* Runs expensive LSCM/overlap/symmetry quality checks on Linux **before**
  Windows compilation; avoids Windows SciPy installation and previous
  Git-checkout failures caused by invalid Windows filenames in an old repo.
* Makes the Windows download obvious: the **only installable executable** is
  `RotateUV_AutoSeam.exe` in `RotateUV-Professional-V4.0-Windows`.
* Preserves `RUVSEAM 1` output, CLI flags and MaxScript compatibility.

**The geometric seam-routing algorithm is unchanged from V3.8.5**, except
for the version string. This is a build/reliability consolidation, **not** a
new distortion-minimizing solver and not proof of perfect UV islands.

## Files

- `src/` — C++ worker and geometric-recognition/seam headers.
- `tests/` — geometry regression suite, `quality_gate.py` and audited baseline.
- `.github/workflows/build-windows.yml` — Linux validated sources → Windows MSVC.
- `optional_maxscripts/` — reference/test-only scripts from previous versions;
  **not required** to install V4.0; keep your current `.mse`/`.mcr` unchanged.
- `INSTALL_V4.0.txt` — exact GitHub and 3ds Max installation steps.
- `RELEASE_NOTES_V4.0.md` — scope, known defects and validation limits.
- `VALIDATION_V4.0.md` — detailed results of actual Linux test execution.

## GitHub build — from a clean repository

1. Extract the full ZIP locally. Preserve the hidden `.github` folder.
2. Upload the **contents** of this folder at your repository root on `main`.
   To avoid old committed invalid Windows filenames, a **new clean GitHub
   repository is preferred** over uploading into an older polluted repo.
3. Open Actions → **Build RotateUV Professional V4.0** → Run workflow.
4. Only replace the local EXE if both jobs are green:
   **Validate on Linux and stage clean sources** and
   **Compile and smoke-test native Windows EXE**.
5. Download **RotateUV-Professional-V4.0-Windows**. Do **not** download the
   `V4.0-internal-source-staging` artifact.

No existing Unfold UV MAXScript, icons, MCR or MSE files need replacing.

## Local Linux algorithm test

```bash
g++ -std=c++17 -O2 -DNDEBUG src/autoseam_worker.cpp -o RotateUV_AutoSeam_Linux_Test
python3 -m pip install 'numpy>=1.26,<3' 'scipy>=1.12,<2'
python3 -I tests/fixtures.py
python3 -I tests/run_regression.py ./RotateUV_AutoSeam_Linux_Test
python3 -I tests/test_stage3_seams.py ./RotateUV_AutoSeam_Linux_Test
python3 -I tests/quality_gate.py ./RotateUV_AutoSeam_Linux_Test
```

### Meaning of a green quality gate

The default gate checks for **new regressions relative to the recorded
baseline** and prints known defects. Run `--strict` only when requiring
zero outstanding defects (the current baseline does not pass strict mode).
The offline UV evaluator uses LSCM, **not** 3ds Max's Unfold3D solver.

### Important known limitations

* The `prim_chamfer_box` fixture has an existing UV self-overlap in the offline
  solver; it remains on the known-defect baseline and **is not fixed** here.
* High-noise rounded-box probes retain known foldovers/overlaps; do not interpret
  fallback topology alone as high-quality UV output.
* The private production asset is **not packaged**. If you add one as
  `tests/assets/production.obj`, ensure you have permission to commit it.
* MAXScript seam-edge mapping and final Unfold3D results still need testing
  in the user's 3ds Max 2026 installation.

See `RELEASE_NOTES_V4.0.md` for exact validation scope.

## Development candidate: native polygon topology / seam-map contract

See [V401_CANDIDATE_README.md](V401_CANDIDATE_README.md). This branch uses
`4.0.1-rc1` and includes an independent `.ms` test harness. Existing V4.0
production behaviour remains the reference and should not be replaced until
interactive testing succeeds.

### V4.0.2 development candidate

See [`V402_RELEASE_NOTES.md`](V402_RELEASE_NOTES.md) for the complete tested
seam-consistency fix, exact GitHub paths and limitations. This candidate has
not yet passed live 3ds Max validation and is not production approved.


### V4.0.3 Option A test candidate — native fillet-loop routing

See [`V403_OPTION_A_README.md`](V403_OPTION_A_README.md). This change locks
closed cap seam loops to complete original polygon-edge rings and connects
four consistent fillet columns; it does not add geometry, alter MAXScript
interfaces, or claim perfect agreement with every authored reference.
V4.0.2 remains the rollback baseline until validated in 3ds Max.
