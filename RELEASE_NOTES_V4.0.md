# RotateUV AutoSeam 4.0.0 — Engineering release notes

## Baseline and scope

Source: audited RotateUV Professional V3.8.5 quality-gate repository.
Core routing algorithm, disk-topology repair, segment-aware rounded box
feature routing, legacy support flags and `RUVSEAM 1` file format **unchanged**.
The C++ version constant is now `4.0.0`; existing tests' version checks updated.

## Reliability / GitHub improvements

- Single authoritative GitHub source ZIP with complete `src/`, `tests/`,
  quality-gate baseline and a hidden `.github/workflows/build-windows.yml`.
- Full regression tests run on Linux using a native Linux test worker, before
  any Windows artifact is created. Linux checkout avoids the previous invalid
  Windows filename problem in old polluted repositories.
- MSVC x64 worker compiled on `windows-latest`; compiled output is tested on
  Windows using a separate standard-library-only smoke test (no SciPy needed).
- Use Node 24 Actions variants for checkout, upload/download and Python setup.
- One identifiable installable program `RotateUV_AutoSeam.exe`, plus SHA256.

## Acceptance and honest limitations

- The new workflow has been checked syntactically and tests can run on Linux,
  but a GitHub-hosted Windows MSVC execution cannot be completed in this
  environment. **A green GitHub Actions run is still required.**
- A successful default `quality_gate.py` run proves no regression against the
  audited reference baseline, **not** zero UV defects.
- Known errors include `prim_chamfer_box` UV self-overlap and two high-noise
  rounded-box probes with local foldovers. A private production model is not
  included and should not be uploaded publicly without permission.
- MAXScript integration, actual Unfold3D overlap and end-user visual quality
  require local testing in 3ds Max 2026.

## Original content preserved

The optional standalone `.ms` and `.mcr` files are provided for source/reference
only. Your existing encrypted Unfold UV MSE and toolbar macro should remain
untouched. Existing tools continue calling `RotateUV_AutoSeam.exe`.
