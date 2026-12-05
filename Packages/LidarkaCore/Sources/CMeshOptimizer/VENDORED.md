# meshoptimizer — vendored copy

| | |
|---|---|
| Upstream | https://github.com/zeux/meshoptimizer |
| Version | v1.3 (tag `v1.3`, commit `9e1f07b159d3cb777f1c67ed31fc11fd117986f4`, 2026-09-25) |
| License | MIT — `LICENSE.md` in this folder, unchanged |
| What is copied | upstream `src/` (all `.cpp` files and `meshoptimizer.h`), byte-for-byte, into `src/` |
| Local changes | none |

Swift uses only the C interface of `meshoptimizer.h` (the target is compiled as C++, Swift imports
the header as C), so no Swift–C++ interop settings are needed anywhere.

Only the files whose functions `MeshSimplifier` calls are compiled (`sources:` in `Package.swift`):
`allocator.cpp`, `indexgenerator.cpp`, `simplifier.cpp`, `vcacheoptimizer.cpp`,
`vfetchoptimizer.cpp`. The rest stays in `src/` unchanged, so an update is a plain copy; add a file
to `sources:` when Swift starts calling one of its functions (a link error names the missing one).

Updating: replace `src/` with the new release's `src/` and `LICENSE.md` with its license, update
this table and `THIRD_PARTY_NOTICES.md` at the repository root, then run
`scripts/swift-linux.sh test` and the remote `build`/`test` jobs.
