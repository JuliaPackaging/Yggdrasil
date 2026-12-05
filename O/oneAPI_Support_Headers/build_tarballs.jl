# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "oneAPI_Support_Headers"
version = v"2026.2.2"

# Collection of sources required to complete build
sources = [
    # https://pypi.org/project/onemkl-sycl-include/2026.2.2/
    FileSource("https://files.pythonhosted.org/packages/14/f5/284b985f75edf64a6eb21d5c460beaf013558ac9cf3615c0e7317ae28ecd/onemkl_sycl_include-2026.2.2-py2.py3-none-manylinux_2_28_x86_64.whl",
               "1a1475894b57297f7249fa3ef294327ecf3f6c6c8e6581ff468914ff9d59e64e"; filename="oneapi-headers.whl"),
]

# Bash recipe for building across all platforms
script = raw"""
cd $WORKSPACE/srcdir
unzip -d oneapi-headers oneapi-headers.whl
cd oneapi-headers/onemkl_sycl_include-2026.2.2.data/data

mkdir $includedir
cp -r include/oneapi $includedir

install_license $WORKSPACE/srcdir/oneapi-headers/onemkl_sycl_include-2026.2.2.dist-info/LICENSE.txt
"""

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = [AnyPlatform()]

# The products that we will ensure are always built
products = [
    FileProduct("include/oneapi/mkl.hpp", :mkl_hpp)
]

# Dependencies that must be installed before this package can be built
dependencies = Dependency[]

# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6")

