# Integrate the complete-loop repair inside your existing worker (one-EXE architecture)

The original repository's `src/autoseam_worker.cpp` was not supplied in this conversation. For that reason this deliverable **does not pretend to contain a modified full worker**. The following source-level hook is sufficient in principle, but it must be placed in the real worker's actual success path after the existing seam file has been fully written and CLOSED. Only edit the real source after checking that location.

## Step 1: add the new file

`src/rounded_box_loop_repair.h`

No `.cpp` or object file is needed for this header-only module. Use C++17 (MSVC `/std:c++17`).

## Step 2: modify your existing worker's `src/autoseam_worker.cpp`

Near the other includes, add:

```cpp
#include "rounded_box_loop_repair.h"
```

In `main`, after the worker **successfully wrote and closed** the `.seams` result file, before success exit, add:

```cpp
akg_autoseam::RepairStats loopStats;
const bool repaired = akg_autoseam::repairSeamFileInPlace(
    argv[1],  // input triangulated OBJ used by the current worker
    argv[2],  // .seams output path, whose output stream is now closed
    &loopStats
);
if (repaired) {
    std::cerr << "AKG COMPLETE-LOOP REPAIR | "
              << loopStats.oldEdges << " -> " << loopStats.newEdges
              << " seams | " << loopStats.oldIslands << " -> "
              << loopStats.newIslands << " islands" << std::endl;
}
```

**Do not insert this while the output stream remains open.** If the worker uses named command-line flags, options, or internal path variables, pass its actual input-OBJ and final output-seams paths instead of assuming `argv[1]` and `argv[2]`. The currently available Unfold UV MAXScript passes exactly two positional arguments: `<in.obj> <out.seams>`.

The hook reads `SEAM <vertexA> <vertexB>` lines from the real result, validates the same mesh that was passed to the worker, computes the global ring-and-connector correction, and atomically attempts to replace the `.seams` output via a protected backup file. If validation fails, it leaves the proposal unchanged.

**Do not alter** `nativeAutoSeamMapGeomPairs`, `Generate`, `Preview`, `Apply`, Unfold3D, UI code, icons, or other workers just to add this C++ repair.

## Step 3: test on raw worker output

Build the worker with the existing GitHub Actions Windows workflow. Before deploying, run the produced EXE on both even and odd chamfer models and inspect its `.seams` output. Verify complete horizontal rings, four vertical join paths, no dangling endpoints and no unnecessary islands.

The included `test2_user.obj` shows that the repair can fix a **vt-derived** example. The actual raw `.seams` output may differ and could fail the conservative detection requirements; if so, **do not lower safety gates blindly**. Capture the raw worker output and adjust recognition based on real evidence.

## Exact GitHub update checklist

### Confirmed in this delivered patch package

- **ADD:** `src/rounded_box_loop_repair.h` — source created and compiled offline.
- **ADD (optional developer tests):** `tools/autoseam_loop_repair_cli.cpp`, `tests/generate_regression_meshes.py`, `tests/run_regression.py`, `tests/test2_user.obj`, `tests/test2_uv_cut_reference.seams`, `tests/regression_results.txt`, `CMakeLists.txt`, and docs.
- **UNMODIFIED:** your existing `src/autoseam_worker.cpp` (not available here).
- **UNMODIFIED:** `src/rounded_box_polygon_paths.h`, `src/rounded_box_seams.h` (not available here).
- **UNMODIFIED:** `.github/workflows/*.yml`, `.ms`, `.mse`, `.mcr`, MZP, icons and installed EXE.
- **GitHub Actions rerun now:** **NO** — this package has not been merged into your repo.
- **Replace local `RotateUV_AutoSeam.exe` now:** **NO** — no new production Windows worker binary has been built.

### Only AFTER integrating the hook into the actual worker source

- **MODIFY:** `src/autoseam_worker.cpp` include + post-output call (shown above).
- **Ensure:** existing compiler targets C++17; if not, adjust the worker build's C++ language flag. Do not change workflow YAML otherwise.
- **GitHub Actions rerun:** **YES** — compile the changed worker source.
- **Local EXE replacement:** **YES**, after successful Windows build and raw-worker tests.
- **All Unfold UV UI files:** remain unchanged.

This package is **not** a complete production release of the custom worker. To return an exact fully integrated, one-EXE repository zip, the original `src/autoseam_worker.cpp` (or current repository ZIP) must be available for source-level integration and build verification.
