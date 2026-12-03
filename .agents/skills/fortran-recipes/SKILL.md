---
name: fortran-recipes
description: Rules for Yggdrasil recipes that compile Fortran or link libgfortran. Use when a build_tarballs.jl uses ${FC} or gfortran, calls expand_gfortran_versions, filters on libgfortran_version, or depends on CompilerSupportLibraries_jll.
---

# Fortran packages

Anything linking libgfortran needs `platforms = expand_gfortran_versions(platforms)` and `Dependency("CompilerSupportLibraries_jll"; compat="X.Y.Z")`, which ships libgfortran to users; [below](#compilersupportlibraries_jll-compat) says how to choose the bound.

## GCC version

`expand_gfortran_versions` tags each platform with libgfortran 5, which GCC 8 and later build. BinaryBuilder picks, from the GCC versions that build a variant's libgfortran, the one closest to `preferred_gcc_version`, so these variants build with GCC 8 or later, C and C++ code included, whatever `preferred_gcc_version` says.

Some recipes pass `old_abis=true`, which also adds libgfortran 3 (GCC 4.8 to 6) and libgfortran 4 (GCC 7) variants. Those build with GCC 6 or 7 even when `preferred_gcc_version` is newer, without warning, so code in any language that needs a newer compiler fails only on them.

## Argument mismatch

gfortran 10 and later reject calls that pass different argument types to the same procedure (`Type mismatch between actual argument at (1) and actual argument at (2)`), common in legacy code that passes buffers to MPI or BLAS. Older gfortran accepts them and does not know `-fallow-argument-mismatch`, so add the flag only where the compiler is 10 or later:

```bash
if (( $(${FC} -dumpversion | cut -d. -f1) >= 10 )); then
    export FFLAGS="${FFLAGS} -fallow-argument-mismatch"
fi
```

## CompilerSupportLibraries_jll compat

Julia ships `CompilerSupportLibraries_jll` as a standard library, so the bound must admit the version every Julia in `julia_compat` ships, which `stdlib/CompilerSupportLibraries_jll/Project.toml` at that Julia's release tag records. In practice the lower bound must not exceed what the oldest Julia in `julia_compat` ships. Raise the lower bound only when the build needs newer libraries, and raise `julia_compat` with it (see [`jll-versioning`](../jll-versioning/SKILL.md)).
