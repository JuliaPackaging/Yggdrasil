using BinaryBuilder2

name = "JpegTurbo"
version = v"3.2.2"

sources = [
    # The release notes say that this is the official source tarball for this release
    ArchiveSource("https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/$(version)/libjpeg-turbo-$(version).tar.gz",
                  "6d47c2b56790451c118a7a5d6a905c7a0f0ca51ba7adeaf5321f576d95ed385a"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/libjpeg-turbo-*

options=(
    -DCMAKE_INSTALL_PREFIX=${prefix}
    -DCMAKE_TOOLCHAIN_FILE="${CMAKE_TARGET_TOOLCHAIN}"
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON
)

if [[ ${target} == riscv64-* ]]; then
    # Disable SIMD to avoid build error
    options+=(-DWITH_SIMD=OFF)
fi

cmake -B build "${options[@]}"
cmake --build build --parallel ${nproc}
cmake --install build

install_license LICENSE.md README.ijg src/spng/libpng-LICENSE.txt
# The bundled libspng and zlib licenses are both named LICENSE
install -Dvm 644 src/spng/LICENSE ${prefix}/share/licenses/${SRC_NAME}/libspng-LICENSE
install -Dvm 644 src/spng/zlib/LICENSE ${prefix}/share/licenses/${SRC_NAME}/zlib-LICENSE
"""

platforms = supported_platforms()

products = [
    LibraryProduct("libjpeg", :libjpeg),
    LibraryProduct("libturbojpeg", :libturbojpeg),
    ExecutableProduct("cjpeg", :cjpeg),
    ExecutableProduct("djpeg", :djpeg),
    ExecutableProduct("jpegtran", :jpegtran),
]

host_dependencies = [
    JLLSource("NASM_jll"),
]

build_tarballs(;
    src_name = name,
    src_version = version,
    sources,
    script,
    platforms,
    products,
    host_dependencies,
    julia_compat = "1.6",
)
