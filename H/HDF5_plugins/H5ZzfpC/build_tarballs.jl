# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
include("../common.jl")

# C implementation of the HDF5 ZFP filter from HDFGroup/hdf5_plugins
name = "H5ZzfpC"
version = hdf5_plugins_ygg_version

sources = hdf5_plugins_sources()

# Bash recipe for building across all platforms
script = hdf5_plugin_script("libh5zzfp", ["ZFP/H5Z-ZFP/src/H5Zzfp.c"]; libs=raw"-lzfp", cflags="-IZFP/H5Z-ZFP/src")

platforms = hdf5_plugins_platforms()

products = [
    hdf5_plugin_product("libh5zzfp"),
]

dependencies = hdf5_plugin_dependencies(platforms,
    Dependency("zfp_jll"; compat="1.0.2"))

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10")
