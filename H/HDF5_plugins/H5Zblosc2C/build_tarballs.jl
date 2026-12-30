# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
include("../common.jl")

# C implementation of the HDF5 BLOSC2 filter from HDFGroup/hdf5_plugins
name = "H5Zblosc2C"
version = hdf5_plugins_version
# Blosc2_jll moved to a new major version (302); a compat change needs a new JLL version.
# 2.2.2: relaxed the HDF5_jll compat to "2.2.3" (see common.jl)
ygg_version = v"2.2.2"

sources = hdf5_plugins_sources()

# Bash recipe for building across all platforms
script = hdf5_plugin_script("libh5blosc2", ["BLOSC2/src/H5Zblosc2.c"]; libs=raw"-lblosc2")

platforms = hdf5_plugins_platforms()

products = [
    hdf5_plugin_product("libh5blosc2"),
]

dependencies = hdf5_plugin_dependencies(platforms,
    Dependency("Blosc2_jll"; compat="302.500.0"))

build_tarballs(ARGS, name, ygg_version, sources, script, platforms, products, dependencies;
               julia_compat="1.10")
