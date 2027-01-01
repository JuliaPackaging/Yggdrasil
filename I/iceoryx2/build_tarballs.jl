using BinaryBuilder, Pkg

name = "iceoryx2"
version = v"0.11.0"

sources = [
    GitSource("https://github.com/eclipse-iceoryx/iceoryx2.git",
              "7eb9f5d90673d2b174151ceb170c2bde394e48cc";
              tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/iceoryx2

# Upstream needs CMake 3.22: use the one from CMake_jll
apk del cmake

# Rust's musl targets link the C runtime statically, which rules out a cdylib
if [[ "${target}" == *-musl* ]]; then
    export RUSTFLAGS="-C target-feature=-crt-static"
fi

RUSTC_ARGS=()
if [[ "${target}" == *-mingw* ]]; then
    # Record the `lib`-prefixed name in the DLL and its import library
    echo "LIBRARY libiceoryx2_ffi_c.dll" > dllname.def
    RUSTC_ARGS+=(-C link-arg=${PWD}/dllname.def)
fi

cargo rustc --release --locked --package iceoryx2-ffi-c --lib -- "${RUSTC_ARGS[@]}"

cmake -S iceoryx2-cmake-modules -B build/cmake-modules \
    -DCMAKE_INSTALL_PREFIX=${PWD}/build/cmake-modules/install \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN}
cmake --install build/cmake-modules --prefix ${PWD}/build/cmake-modules/install

cmake -S iceoryx2-c -B build/c \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH=${PWD}/build/cmake-modules/install \
    -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH \
    -DRUST_BUILD_ARTIFACT_PATH=${PWD}/target/${rust_target}/release
cmake --build build/c --parallel ${nproc}
cmake --install build/c

if [[ "${target}" == *-mingw* ]]; then
    # Upstream installs the DLL into `lib`, under the name without the `lib` prefix
    install -Dvm 755 ${prefix}/lib/iceoryx2_ffi_c.dll "${libdir}/libiceoryx2_ffi_c.dll"
    rm -v ${prefix}/lib/iceoryx2_ffi_c.dll
fi

install_license LICENSE-APACHE LICENSE-MIT NOTICE.md
"""

platforms = supported_platforms()
# iceoryx2 doesn't compile: 32-bit `time_t` mismatches in its POSIX layer
filter!(p -> !(libc(p) == "musl" && nbits(p) == 32), platforms)
filter!(p -> !(Sys.iswindows(p) && nbits(p) == 32), platforms)

products = [
    LibraryProduct("libiceoryx2_ffi_c", :libiceoryx2_ffi_c),
    FileProduct("include/iceoryx2/v$(version.major).$(version.minor).$(version.patch)/iox2/iceoryx2.h", :iceoryx2_h),
]

dependencies = [
    HostBuildDependency(PackageSpec(; name="CMake_jll", version="3.31.9")),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               compilers=[:c, :rust], julia_compat="1.6")
