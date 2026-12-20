# Copyright (c) d-SEAMS developers
# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = joinpath(@__DIR__, "..", "..")
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "libseams"
version = v"2.19.0"

sources = [
    ArchiveSource("https://github.com/d-SEAMS/seams-core/releases/download/v$(version)/seams-core-$(version).tar.gz",
                  "815a909d56103e6cdde7c2ee81e806eb577b072bcc54958ce0514000428cc913"),
    DirectorySource(joinpath(@__DIR__, "bundled"); target = "seams-overlays"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/seams-core-*
cp -Rv subprojects/packagefiles/backward-cpp/. subprojects/backward-cpp-1.6/
atomic_patch -p1 ${WORKSPACE}/srcdir/seams-overlays/patches/cargo-cross-artifacts.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/seams-overlays/patches/coverage-dispatch.patch
export CARGO_NET_OFFLINE=true
export CARGO_BUILD_TARGET="${rust_target}"
# LinkCell uses this flag to leave ISA selection to the compiler wrapper.
export BB_FULL_TARGET="${BB_FULL_TARGET:-${bb_full_target:-$target}}"
# The C dependencies of Rust crates use the target compiler and archiver.
cargo_target_env=${rust_target//-/_}
export "CC_${cargo_target_env}=${target}-cc"
export "AR_${cargo_target_env}=${target}-ar"
if [[ "${rust_target}" == riscv64* ]]; then
    # The cc crate adds -march=rv64gc to LMDB, conflicting with the wrapper.
    export CRATE_CC_NO_DEFAULTS=1
    export "CFLAGS_${cargo_target_env}=-O2 -fPIC"
fi
if [[ "${rust_target}" == x86_64-unknown-linux-gnu ]]; then
    # The cross sysroot uses zlib-compressed ELF sections.
    export RUSTFLAGS="${RUSTFLAGS:+${RUSTFLAGS} }-Clinker-features=-lld"
fi
if [[ "${rust_target}" == *-linux-musl ]]; then
    # Readcon ships shared libraries, so link musl dynamically.
    export RUSTFLAGS="${RUSTFLAGS:+${RUSTFLAGS} }-Ctarget-feature=-crt-static"
    atomic_patch -p1 ${WORKSPACE}/srcdir/seams-overlays/patches/musl-runtime.patch
fi
export CMAKE_BUILD_PARALLEL_LEVEL=2 CARGO_BUILD_JOBS=2
if [[ "${target}" == *apple* ]]; then
    export LIBOMP_PREFIX="${prefix}"
fi
export PATH="${host_bindir}:${PATH}"
# The nested Chemfiles install uses the private prefix selected by Meson.
sed '/^ *set(CMAKE_INSTALL_PREFIX /d' "${CMAKE_TARGET_TOOLCHAIN}" > seams-chemfiles-toolchain.cmake
cat >> seams-chemfiles-toolchain.cmake <<'EOF'
set(CMAKE_JOB_POOLS "build=2" CACHE STRING "")
set(CMAKE_JOB_POOL_COMPILE build CACHE STRING "")
set(CMAKE_JOB_POOL_LINK build CACHE STRING "")
EOF
cat > seams-chemfiles-cross.ini <<EOF
[properties]
cmake_toolchain_file = '${PWD}/seams-chemfiles-toolchain.cmake'
EOF

meson setup build \
    --cross-file="${MESON_TARGET_TOOLCHAIN}" --cross-file=seams-chemfiles-cross.ini \
    --buildtype=release --prefix="${prefix}" --libdir="${libdir}" \
    --wrap-mode=nodownload \
    -Ddefault_library=shared \
    -Dwith_tests=false \
    -Dwith_cli=true \
    -Dwith_rgsafemath=enabled \
    -Dwith_lammps=disabled \
    -Dwith_gromacs=disabled \
    -Dwith_openmm=disabled \
    -Dwith_plumed=disabled \
    -Dwith_mpi=disabled \
    -Dwith_gpulite=disabled \
    -Dwith_openmp_offload=disabled \
    -Dwith_ira=disabled \
    -Dwith_spglib=disabled \
    -Dwith_csm=disabled \
    -Dwith_sphericart=disabled \
    -Dwith_nauty=disabled \
    -Dwith_blas=disabled \
    -Dwith_chemfiles=enabled -Duse_vendored_chemfiles=enabled \
    -Dwith_readcon=enabled \
    -Dwith_minimage=enabled \
    -Dwith_backward=auto || {
    # Meson captures the nested Chemfiles configure output.
    tail -n 120 build/meson-logs/meson-log.txt >&2
    exit 1
}
meson compile -C build -j 2

meson install -C build --no-rebuild
install_license LICENSE
install -Dvm 644 third_party/argum/LICENSE "${WORKSPACE}/srcdir/LICENSE.argum"
install_license "${WORKSPACE}/srcdir/LICENSE.argum"
for dep in subprojects/{linkcell,rgsafemath,minimage,readcon-core,readcon-db,vesin}; do
    notice="${WORKSPACE}/srcdir/LICENSE.${dep##*/}"
    install -Dvm 644 "$dep/LICENSE" "$notice"
    install_license "$notice"
done
"""

# C++20 headers (<concepts>, <span>, <ranges>) are missing from the default
# macOS SDK.
sources, script = require_macos_sdk("14.5", sources, script; deployment_target = "11.0")

platforms = supported_platforms()
filter!(p -> nbits(p) == 64, platforms) # The CRT accumulator requires __int128.
filter!(!Sys.iswindows, platforms) # The Rust overlays use POSIX library names and linker flags.
filter!(!Sys.isfreebsd, platforms) # LinkCell's fused OpenMP kernels require Linux or macOS.
platforms = expand_cxxstring_abis(platforms)

products = [
    LibraryProduct("liblinkcell_eh", :liblinkcell_eh),
    LibraryProduct("libyodaLib", :libyodaLib),
    LibraryProduct("libseams", :libseams),
    LibraryProduct("libseams_lang", :libseams_lang),
    LibraryProduct("libreadcon_core", :libreadcon_core),
    LibraryProduct("libreadcon_db", :libreadcon_db),
    LibraryProduct("libseams-chemfiles", :libseams_chemfiles),
    ExecutableProduct("seams", :seams),
]

dependencies = [
    # The 3.47.2+2 artifact set lacks riscv64 Linux.
    Dependency("SQLite_jll"; compat = "3.48.0"),
    HostBuildDependency(PackageSpec(name = "CMake_jll", version = "3.31.9")),
    BuildDependency(PackageSpec(name = "Eigen_jll", uuid = "bc6bbf8a-a594-5541-9c57-10b0d0312c70",
                                version = "3.4")),
    # 1.1.2 supplies riscv64 build artifacts. Julia 1.10 ships the 1.0.5 runtime.
    Dependency(PackageSpec(name = "CompilerSupportLibraries_jll", uuid = "e66e0078-7015-5450-92f7-15fbd957f2ae"),
               v"1.1.2";
               platforms = filter(!Sys.isapple, platforms), compat = "1.0.5"),
    Dependency(PackageSpec(name = "LLVMOpenMP_jll", uuid = "1d63c593-3942-5779-bab2-d838dc0a180e");
               platforms = filter(Sys.isapple, platforms), compat = "17.0.6, 18, 19, 20, 21, 22, 23"),
]

# C++20 (<numbers>, <span>, std::from_chars on integers) needs GCC 12 and,
# on macOS, LLVM 17.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat = "1.10", compilers = [:c, :rust], preferred_gcc_version = v"12",
               preferred_llvm_version = v"17")
