using BinaryBuilder, Pkg

name = "blockSQP2"
version = v"0.2.2"
sources = [
    GitSource("https://github.com/ReWittmann/blockSQP2.git", "686c461fe89a468c51b2ed8989933c04750dfdaa"),
]


const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))
macos_sdk_sources["26.1"] = FileSource("https://github.com/joseluisq/macosx-sdks/releases/download/26.1/MacOSX26.1.sdk.tar.xz",
                                       "beee7212d265a6d2867d0236cc069314b38d5fb3486a6515734e76fa210c784c"
)

script = raw"""
    
apk del cmake
cd ${WORKSPACE}/srcdir/blockSQP2
mv CMake/CMakeListsBinaryBuilderjl.cmake CMakeLists.txt

LOBSUFFIX=""

mkdir build && cd build
cmake \
    -DCMAKE_INSTALL_PREFIX=$prefix \
    -DCMAKE_FIND_ROOT_PATH=$prefix \
    -DCMAKE_PREFIX_PATH=$prefix \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCBLAS_SUFFIX="$LOBSUFFIX" \
    -DINCLUDE_DIR=${includedir} \
    -DMUMPS_LIBRARIES="${libdir}/libdmumps.${dlext}" \
    -DMUMPS_COMMON_LIBRARY="${libdir}/libmumps_common.${dlext}" \
    -DMUMPS_PORD_LIBRARY="${libdir}/libpord.${dlext}" \
    -DMUMPS_MPISEQ_LIBRARY="${libdir}/libmpiseq.${dlext}" \
    -S .. \
    -B .
make
make install
install_license ${WORKSPACE}/srcdir/blockSQP2/LICENSE
mkdir ${prefix}/share/licenses/blockSQP
cp ${WORKSPACE}/srcdir/blockSQP2/blockSQP2/LICENSE ${prefix}/share/licenses/blockSQP/LICENSE

mkdir ${prefix}/share/licenses/qpOASES 
cp ${WORKSPACE}/srcdir/blockSQP2/blockSQP2/dep/modified_qpOASES/LICENSE ${prefix}/share/licenses/qpOASES/LICENSE
"""
    # -DBLASFEO_LIBRARY="${libdir}/libblasfeo.${dlext}" \
    # -DBLASFEO_INCLUDE_DIR="${includedir}/../blasfeo/include" \

sources, script = require_macos_sdk("26.1", sources, script)
#Macos sdk 15.0+ is too large to fit in the 1G space available, so mount more.
mount_command = raw"""

if [[ "${target}" == *-apple-* ]]; then
    mount -t tmpfs -o size=2G tmpfs "/opt/${target}/${target}/sys-root"
fi

"""
script = mount_command*script

platforms = supported_platforms()
platforms = expand_cxxstring_abis(platforms)
filter!(p -> !(arch(p) == "i686"), platforms)
filter!(p -> !(libc(p) == "musl"), platforms)
filter!(p -> !(arch(p) == "riscv64"), platforms)
filter!(p -> !(os(p) == "freebsd"), platforms)

# Testing
# platforms = Platform[Platform("x86_64", "linux"; libc = "glibc", cxxstring_abi = "cxx11")]


products = [
    LibraryProduct("libblockSQP2_jl", :libblockSQP2_jl)
]

dependencies = [
    Dependency(PackageSpec(name="MUMPS_seq_jll",
                uuid="d7ed1dd3-d0ae-5e8e-bfb4-87a502085b8d"),
                compat="500.900.100"),
    # Already pulled in by MUMPS_seq_jll:
    # Dependency(PackageSpec(name="libblastrampoline_jll", 
    #             uuid="8e850b90-86db-534c-a0d3-1478176c7d93"), 
    #             compat="5.4.0")
    # Convenience: Fetch OpenBLAS32 to obtain the correct headers, 
    #              but link libblastrampoline.
    Dependency(PackageSpec(name="OpenBLAS32_jll",
                uuid="656ef2d0-ae68-5445-9ca0-591084a874a2"),
                compat="0.3.34"),
    # Dependency(PackageSpec(name="blasfeo_jll",
    #             uuid="6b574d4a-bb57-5a4b-b7e6-1c794c903646"),
    #             compat="v0.1.4"),
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll",
                uuid="e66e0078-7015-5450-92f7-15fbd957f2ae")),
    HostBuildDependency(PackageSpec(; name="CMake_jll"))
    ]

# OpenBLAS32 is built with GCC 13 on powerpc64le.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
        julia_compat="1.11", preferred_gcc_version=v"13")
