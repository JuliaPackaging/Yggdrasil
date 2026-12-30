using BinaryBuilder, Pkg

name = "chdb"
version = v"26.12.0"

release_url = "https://github.com/chdb-io/chdb-core/releases/download/v$(version)"

# Upstream's release libraries, which its CI builds from the tag v$(version), rather than a build
# from source. chDB is ClickHouse built as a library. Its build supports only its own toolchain
# setup: a sysroot and a libc++ among its 135 submodules, no compiler flags from outside, and on
# Linux a pinned nightly Rust with `-Zbuild-std`. `libchdb` is not a CMake target either, but linked
# by a script from the link command of the `clickhouse` program. It can be built here once upstream
# has a CMake target for `libchdb` that accepts an external sysroot and a stable Rust.
sources = [
    ArchiveSource("$(release_url)/linux-x86_64-libchdb.tar.gz", "5f8485f11236b785368e7d70c3ade062c62fdae363bd04fadac201657b5e393a"; unpack_target="x86_64-linux-gnu"),
    ArchiveSource("$(release_url)/linux-aarch64-libchdb.tar.gz", "4f58de26370adbe0a4122823600f7c8695ee17c89fe38d5e5b9722ffd0d1eeb6"; unpack_target="aarch64-linux-gnu"),
    ArchiveSource("$(release_url)/macos-x86_64-libchdb.tar.gz", "eefd563f346b168d68f7248591e0e934c1f34f45b1b87121398f4fb30d900de4"; unpack_target="x86_64-apple-darwin20"),
    ArchiveSource("$(release_url)/macos-arm64-libchdb.tar.gz", "1f5e3cf8d04a59d75d7c4501881b1190396adc5c961f1d13c78b4e836ede4cdc"; unpack_target="aarch64-apple-darwin20"),
    # The tarballs have no license file
    FileSource("https://raw.githubusercontent.com/chdb-io/chdb-core/refs/tags/v$(version)/LICENSE.txt", "8ac615b4d08ee7dd746a3e9ef5b249ea441c7a2be42eab0c94548d630cc618a2"),
]

script = raw"""
cd ${WORKSPACE}/srcdir
# Upstream names the library libchdb.so on macOS too
install -Dvm 755 "${target}/libchdb.so" "${libdir}/libchdb.${dlext}"
install -Dvm 644 "${target}/chdb.h" "${includedir}/chdb.h"
install -Dvm 644 "${target}/chdb.hpp" "${includedir}/chdb.hpp"
install_license LICENSE.txt
"""

platforms = supported_platforms()
# Upstream releases libraries for these architectures only
filter!(p -> arch(p) in ("x86_64", "aarch64"), platforms)
# and for these operating systems. The Linux libraries need glibc.
filter!(p -> Sys.isapple(p) || (Sys.islinux(p) && libc(p) == "glibc"), platforms)

products = [
    # Upstream builds for x86-64-v3 (AVX2) and, on Linux, ARMv8.2. On an older CPU the library dies
    # with SIGILL while it is loaded, so the JLL must not do that at `using`.
    LibraryProduct("libchdb", :libchdb; dont_dlopen=true),
]

# On macOS the library uses the system's libiconv. Libiconv_jll cannot replace it: the library
# imports `iconv`, which is `libiconv` there.
dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6")
