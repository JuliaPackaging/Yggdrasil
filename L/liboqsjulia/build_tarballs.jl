using BinaryBuilder

name = "liboqsjulia"
version = v"0.1.0"

# The Julia package tag follows General registration; pin the public ABI 8 source commit.
sources = [GitSource(
    "https://github.com/AKG451/LibOQS.jl.git",
    "901a6fac21e9633b5f0e24c463b15e3219df4315",
)]

script = raw"""
cd ${WORKSPACE}/srcdir/LibOQS.jl
install_license LICENSE
OQS_LIBRARY_ARG="-DOQS_LIBRARY_DIR=${libdir}"
if [[ ${target} == *-mingw* ]]; then
  # MinGW links against the import library in lib; libdir points to bin.
  OQS_LIBRARY_ARG="-DOQS_LIBRARY=${prefix}/lib/liboqs.dll.a"
fi
cmake -S . -B build \
  -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
  -DCMAKE_INSTALL_PREFIX=${prefix} \
  -DCMAKE_BUILD_TYPE=Release \
  -DOQS_INCLUDE_DIR=${includedir} \
  "${OQS_LIBRARY_ARG}" \
  -DOQSJULIA_BUILD_TESTS=OFF
cmake --build build --parallel ${nproc}
cmake --install build
"""

products = [LibraryProduct("liboqsjulia", :liboqsjulia)]
platforms = supported_platforms()
dependencies = [Dependency("liboqs_jll"; compat="~0.17.0")]

# Match the GCC 11 toolchain used by liboqs_jll 0.17.0.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", preferred_gcc_version=v"11")
