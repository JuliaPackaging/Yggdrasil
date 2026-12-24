# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "libseams"
version = v"2.20.2"

sources = [
    ArchiveSource("https://github.com/d-SEAMS/seams-core/releases/download/v$(version)/seams-core-$(version).tar.gz",
                  "0003aa4740292ae6757940b70d18550d8c8533ce0d076f585f5bb901c63972ac"),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/seams-core-*
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/packaging-fixes.patch

# The archive vendors every crate.
export CARGO_NET_OFFLINE=true
# The C sources inside the crates use the target's compiler and archiver.
export CC_${rust_target//-/_}=${target}-cc
export AR_${rust_target//-/_}=${target}-ar
# With this set, linkcell leaves the instruction set to the compiler wrapper.
export BB_FULL_TARGET=${bb_full_target}
if [[ "${target}" == *-apple-* ]]; then
    # linkcell looks for libomp here.
    export LIBOMP_PREFIX=${prefix}
    # The libc crate links libiconv, which nothing here calls.
    export RUSTFLAGS="-C link-arg=-Wl,-dead_strip_dylibs"
elif [[ "${target}" == *-musl* ]]; then
    # The readcon libraries are cdylibs, which need the dynamic C runtime.
    export RUSTFLAGS="-C target-feature=-crt-static"
elif [[ "${target}" == x86_64-* ]]; then
    # rust-lld, the default for this target, rejects the compressed sections of the sys-root.
    export RUSTFLAGS="-C linker-features=-lld"
elif [[ "${target}" == riscv64-* ]]; then
    # The cc crate adds -march=rv64gc, which the compiler wrapper rejects.
    export CRATE_CC_NO_DEFAULTS=1
    export CFLAGS_${rust_target//-/_}="-O2 -fPIC"
fi

# Meson builds the engine's patched Chemfiles with CMake while it configures.
export PATH="${host_bindir}:${PATH}"
export CMAKE_BUILD_PARALLEL_LEVEL=${nproc}

# Left on auto, an optional backend is linked whenever the build finds it.
meson setup build \
    --cross-file="${MESON_TARGET_TOOLCHAIN}" \
    --buildtype=release \
    --wrap-mode=nodownload \
    -Dwith_tests=false \
    -Dwith_openmp=enabled \
    -Dwith_chemfiles=enabled \
    -Duse_vendored_chemfiles=enabled \
    -Dwith_minimage=enabled \
    -Dwith_readcon=enabled \
    -Dwith_blas=disabled \
    -Dwith_gpulite=disabled \
    -Dwith_gromacs=disabled \
    -Dwith_highway=disabled \
    -Dwith_ira=disabled \
    -Dwith_lammps=disabled \
    -Dwith_nauty=disabled \
    -Dwith_openmm=disabled \
    -Dwith_plumed=disabled \
    -Dwith_spglib=disabled \
    -Dwith_sphericart=disabled
meson compile -C build -j ${nproc}
# The seams program compiles in backward-cpp's header and needs no library of it.
meson install -C build --no-rebuild --skip-subprojects=backward-cpp
# Nothing links the static Readcon libraries, two thirds of the installed size.
rm -v ${prefix}/lib/libreadcon_{core,db}.a

install_license LICENSE LICENSE.note scripts/licenses/backward-cpp.txt
chemfiles=build/chemfiles-fetch/_deps/chemfiles
for license in third_party/argum/LICENSE \
    subprojects/{linkcell,minimage,readcon-core,readcon-db,rgsafemath}/LICENSE \
    ${chemfiles}-src/LICENSE ${chemfiles}-build/external/*/{LICENSE*,COPYING}; do
    install -Dvm 644 ${license} ${prefix}/share/licenses/${SRC_NAME}/LICENSE.$(basename $(dirname ${license}))
done
"""

# The C++20 concepts and std::in_range are missing from the 11.3 SDK. std::atomic::wait
# needs macOS 11.
sources, script = require_macos_sdk("12.3", sources, script; deployment_target="11.0")

platforms = supported_platforms()
filter!(p -> nbits(p) == 64, platforms) # __int128 in the CRT accumulator
filter!(!Sys.iswindows, platforms) # Windows not supported
filter!(!Sys.isfreebsd, platforms) # FreeBSD not supported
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
    # 3.47.2 has no riscv64 build.
    Dependency("SQLite_jll"; compat="3.48.0"),
    # The Chemfiles build needs CMake 3.24.
    HostBuildDependency(PackageSpec(; name="CMake_jll", version="3.31.9")),
    # The engine is tested with Eigen 3.4 only.
    BuildDependency(PackageSpec(; name="Eigen_jll", version="3.4")),
    # 1.1.2 has riscv64 builds. Julia 1.10 ships 1.0.5.
    Dependency("CompilerSupportLibraries_jll", v"1.1.2"; platforms=filter(!Sys.isbsd, platforms), compat="1.0.5"),
    # Clang 19 and later call __kmpc_dispatch_deinit, which older libomp lacks.
    Dependency("LLVMOpenMP_jll"; platforms=filter(Sys.isbsd, platforms), compat="19.1.7 - 23"),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.10", # as Dseams.jl, the package that uses this JLL
               compilers=[:c, :rust],
               preferred_gcc_version=v"12") # GCC 11.1 lacks the AMX intrinsics
