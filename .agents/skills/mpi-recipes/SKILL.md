---
name: mpi-recipes
description: Rules for Yggdrasil recipes that use MPI. Use when a build_tarballs.jl depends on an MPI implementation or on a JLL with MPI variants, includes platforms/mpi.jl or calls MPI.augment_platforms, links libmpi, msmpi or mpif, or uses the mpi platform tag.
---

# MPI packages

MPI recipes use a platform-tag augmentation scheme so a single set of JLLs can be retargeted at runtime via `MPIPreferences.jl`; without a preference, MPICH is used (MicrosoftMPI on Windows). Five ABIs are supported (`MPIABI`, `MPICH`, `MPItrampoline`, `OpenMPI`, `MicrosoftMPI`); the orchestration lives in `platforms/mpi.jl`.

Standard recipe shape (see `H/HelloWorldMPI/HelloWorldMPIC` and `H/HelloWorldMPI/HelloWorldMPIFortran`):

```julia
const YGGDRASIL_DIR = "../.."                     # the repository root
include(joinpath(YGGDRASIL_DIR, "platforms", "mpi.jl"))
# ...
platforms = supported_platforms()
platforms = expand_gfortran_versions(platforms)   # if Fortran code
platforms, dependencies = MPI.augment_platforms(platforms)
append!(dependencies, [
    # the recipe's other dependencies
])
augment_platform_block = """
    using Base.BinaryPlatforms
    $(MPI.augment)
    augment_platform!(platform::Platform) = augment_mpi!(platform)
"""
ENV["MPITRAMPOLINE_DELAY_INIT"] = "1"             # for the MPItrampoline variants
build_tarballs(...; augment_platform_block, julia_compat="1.10", ...)
```

Start `dependencies` from what `MPI.augment_platforms` returns, as above: appending its list to a `Dependency[]` converts the `MPIPreferences` runtime dependency, with a deprecation warning.

`MPI.augment_platforms` expands each base platform into one variant per allowed ABI, adds an `mpi=<abi>` tag, and returns the matching `Dependency` list (including `MPIPreferences`). Its default compat bounds are good; only pass `MPICH_compat=` etc. when a package genuinely needs it.

Keep every ABI it adds: many HPC systems' MPI installations don't provide the MPI ABI yet. MPItrampoline is being phased out: users should switch to MPIABI, but recipes keep building MPItrampoline variants so those who haven't still get updates. When a recipe must limit the ABIs, e.g. to cut the number of CUDA variants, keep MPIABI and MPICH, MicrosoftMPI for Windows, and MPItrampoline where an earlier version shipped it.

Recurring gotchas:

- **Platform availability** per ABI is encoded in the `mpi_abis` table in `platforms/mpi.jl`; don't re-filter in the recipe.
- **Expand before augmenting**: call `expand_gfortran_versions`, `expand_cxxstring_abis`, etc. *before* `MPI.augment_platforms`. Filtering afterwards is fine.
- **`julia_compat`** must be at least `"1.10"`: `MPI.augment_platforms` adds `MPICH_jll` 5, which requires Julia 1.10. With a lower bound the build passes, but General's AutoMerge cannot install the JLL on the oldest Julia it admits and blocks the registration. Many existing MPI recipes still have a lower one; raise it whenever you change them.
- **Per-ABI linking** is selected with `if [[ ${bb_full_target} == *mpiabi* ]]; then …` blocks. Each ABI provides different libraries (C, then Fortran):
  - `mpiabi`: `libmpi_abi`; `libmpif` (from `mpif_jll`)
  - `mpich`: `libmpi`; `libmpifort`
  - `mpitrampoline`: `libmpitrampoline`
  - `openmpi`: `libmpi`; `libmpi_mpifh`, `libmpi_usempif08`, `libmpi_usempi_ignore_tkr`
  - `microsoftmpi`: `msmpi`, also named `msmpi64` on x86_64
- **Audit**: when the platforms include MPItrampoline variants, set `ENV["MPITRAMPOLINE_DELAY_INIT"] = "1"` before `build_tarballs`, so MPItrampoline doesn't look for `mpiwrapper.so` when the audit dlopens the products. Without them it isn't needed.
- **Windows** has only MicrosoftMPI. Filtering to one ABI, e.g. `filter!(p -> p["mpi"] == "mpiabi", platforms)`, drops Windows; allow `microsoftmpi` too to keep it.
- **Code that doesn't call MPI**, such as a plugin for a library with MPI variants, gets no MPI variants of its own: don't call `MPI.augment_platforms`. When the dependency's headers include `mpi.h`, add `MPICH_jll`, and `MicrosoftMPI_jll` for Windows, as a `BuildDependency` for the header (see `H/HDF5_plugins/common.jl`).
- **MPItrampoline compiler wrappers** remember the compilers MPItrampoline was built with. Recipes using `mpicc` etc. must `export MPITRAMPOLINE_CC=${CC} MPITRAMPOLINE_CXX=${CXX} MPITRAMPOLINE_FC=${FC}`.
- **CMake**'s FindMPI finds the C library of every ABI, MicrosoftMPI included, from `-DMPI_HOME=${prefix}` alone (see `H/HelloWorldMPI/HelloWorldMPIC`). Fortran on Windows needs more; see `H/HelloWorldMPI/HelloWorldMPIFortran`.
- **GCC**: the MPI JLLs ship only libgfortran 5 builds. A recipe that doesn't call `expand_gfortran_versions` needs `preferred_gcc_version=v"8"` or later to match them.
- **MPIABI** provides only the C bindings. Packages that call MPI from Fortran get the Fortran bindings from `mpif_jll`, added for the MPIABI platforms only: `Dependency("mpif_jll"; compat="1.0.1", platforms=filter(p -> p["mpi"] == "mpiabi", platforms))`, where `platforms` is the result of `MPI.augment_platforms`. See `H/HelloWorldMPI/HelloWorldMPIFortran`.
