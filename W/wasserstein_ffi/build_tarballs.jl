# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg

name = "wasserstein_ffi"
version = v"0.1.1"

# Collection of sources required to complete this build
sources = [
    # The JLL ships the `wasserstein-ffi` C ABI cdylib from the main
    # repository.  The pin is a master commit rather than the tagged release
    # (v0.1.8) because the LEMON license file this recipe installs postdates
    # that tag; the code is unchanged from v0.1.8 apart from a benchmark
    # hook's visibility and the C++ standard declaration in the core crate's
    # build script, and the commit is not tagged, so no `tag=` is passed.
    GitSource("https://github.com/nishaq503/wasserstein.git",
              "9af3daa740aa7a694facd493dae38af5d560d511"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/wasserstein

# musl targets default to a static CRT, which rules out a `cdylib`.
if [[ "${target}" == *-musl* ]]; then
    export RUSTFLAGS="-C target-feature=-crt-static"
fi

# The core crate compiles the vendored LEMON/mcmf.cpp C++ sources through the
# `cc` crate, so the C/C++ toolchain of `compilers = [:c, :rust]` is enough;
# no cmake is involved.  build.rs regenerates the committed C header with
# cbindgen, a build dependency Cargo compiles for the host.
cargo build --release --locked -p wasserstein-ffi

# The crate declares crate-type = ["cdylib", "rlib"], so the plain build
# emits the cdylib; the glob matches `foo.dll` on Windows too.
install -Dvm 755 target/${rust_target}/release/*wasserstein_ffi.${dlext} -t "${libdir}"

# The repository is MIT; the vendored LEMON solver sources are under the Boost
# Software License 1.0.  Both files are named LICENSE and install_license keys
# on basename, so stage the LEMON one under a distinct name.
cp -v crates/wasserstein/lemon/LICENSE "${WORKSPACE}/LICENSE-LEMON"
install_license LICENSE "${WORKSPACE}/LICENSE-LEMON"
"""

# Windows is excluded per the General registration review
# (JuliaRegistries/General#181001): it is not required for this JLL, and on
# excluded platforms `wasserstein_ffi_jll.is_available()` is false, so the
# Wasserstein.jl binding raises a clear error on first use.  Remove this
# filter once a Windows build is verified.
platforms = filter!(p -> !Sys.iswindows(p), supported_platforms())

# The products that we will ensure are always built
products = [
    LibraryProduct(["libwasserstein_ffi", "wasserstein_ffi"], :libwasserstein_ffi),
]

# Dependencies that must be installed before this package can be built
# The cdylib links libgcc_s.so.1 for unwinding on Linux and FreeBSD, which
# CompilerSupportLibraries_jll provides.  The bound admits the CSL version
# every Julia in `julia_compat` ships (1.0.5 on 1.10 through 1.5.5 on 1.13);
# on platforms where CSL ships no artifact the build proceeds without it.
dependencies = [Dependency("CompilerSupportLibraries_jll"; compat = "1")]
# Build the tarballs, and possibly a `build.jl` as well.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat = "1.10", compilers = [:c, :rust],
               # The core crate compiles mcmf.cpp through the `cc` crate, which
               # passes `-march=x86-64` (cc >= 1.14, "match rustc's CPU"); the
               # default wrapper rejects any `-march` and exits 1.  The locked
               # microarchitecture is the cc-supplied baseline anyway.
               lock_microarchitecture = false)