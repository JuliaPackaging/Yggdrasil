using BinaryBuilder

name = "ncbi_vdb"
version = v"3.4.1"

sources = [
    GitSource(
        "https://github.com/ncbi/ncbi-vdb.git",
        "28118ec6254c1a1acbf47ecbdc775d693f178573";
        tag = string(version),
    ),
    DirectorySource("./bundled"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/ncbi-vdb
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/compression-jlls.patch
atomic_patch -p1 ${WORKSPACE}/srcdir/patches/musl-gettid.patch
# VDB's CMake picks the platform headers from the build host's OS; pick them from the target's
sed -i 's/CMAKE_HOST_SYSTEM_NAME/CMAKE_SYSTEM_NAME/g' build/env.cmake
# On macOS it also passes Apple ranlib's flags, which llvm-ranlib rejects; use CMake's defaults
sed -i -e '/_ARCHIVE_CREATE/d' -e '/_ARCHIVE_FINISH/d' build/env.cmake

# Packaging mode skips the installer that updates /usr/include and /etc.
cmake -B build-bb \
    -DCMAKE_TOOLCHAIN_FILE="${CMAKE_TARGET_TOOLCHAIN}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${prefix}" \
    -DCMAKE_INSTALL_LIBDIR="${libdir}" \
    -DINST_INCDIR="${includedir}/ncbi-vdb" \
    -D_NCBIVDB_CFG_PACKAGING=ON \
    -DBUILD_SHARED_LIBS=ON
cmake --build build-bb --parallel "${nproc}" --target ncbi-vdb ncbi-wvdb
cmake --install build-bb

# VDB searches for built-in configuration relative to the shared library.
for config in default.kfg certs.kfg; do
    install -Dvm 644 "interfaces/kfg/ncbi/${config}" "${prefix}/etc/ncbi/${config}"
done

install_license LICENSE
# VDB uses its bundled, namespaced copy of Mbed TLS.
install_license /usr/share/licenses/APL2
install_license /usr/share/licenses/LGPL-2.1+
"""

platforms = supported_platforms()
# VDB's Windows build expects MSVC. On FreeBSD, Zstd_jll has no libzstd.pc for the pkg-config lookup.
filter!(p -> Sys.islinux(p) || Sys.isapple(p), platforms)
# Upstream only detects x86_64, AArch64, and an ARMv7 mode with forced CPU features.
filter!(p -> arch(p) in ("x86_64", "aarch64"), platforms)

products = [
    LibraryProduct("libncbi-vdb", :libncbi_vdb),
    LibraryProduct("libncbi-wvdb", :libncbi_wvdb),
]

dependencies = [
    Dependency("Bzip2_jll"; compat = "1.0.8"),
    # Julia 1.6 ships CompilerSupportLibraries_jll 0.3.6.
    Dependency("CompilerSupportLibraries_jll"; compat = "0.3.6 - 1"),
    Dependency("Zlib_jll"; compat = "1.2.11"),
    Dependency("Zstd_jll"; compat = "1.5.7"),
]

# The VDB build requires C++17.
build_tarballs(
    ARGS, name, version, sources, script, platforms, products, dependencies;
    julia_compat = "1.6", preferred_gcc_version = v"8",
)
