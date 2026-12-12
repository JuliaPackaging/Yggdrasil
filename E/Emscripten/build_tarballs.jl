using BinaryBuilder, Pkg

name = "Emscripten"
version = v"6.0.9"

# Upstream's prebuilt release, as emsdk installs it: LLVM, Binaryen and Emscripten.
# Not built from source: each release pins an unreleased LLVM snapshot (stable LLVM is
# unsupported: https://github.com/emscripten-core/emscripten/issues/11362). A source build
# needs clang and lld at llvm_revision, Binaryen at binaryen_revision, and `npm ci`.
# Build ID of each release:
# https://github.com/emscripten-core/emsdk/blob/main/emscripten-releases-tags.json
releases_build = "f04ea239d533260dd1db760dd2d668d5f9a88d6b"
# From the build's DEPS file, only for the LLVM and Binaryen licenses the archives lack
llvm_revision = "b158b0ae6c559f87be325b8f427c5588e6a48823"
binaryen_revision = "d03c25ea43d8f147fc222f9b88ff3bf641abe8da"
# On macOS, emsdk's own Python (emsdk_manifest.json). It links only system libraries, so
# Emscripten's /bin/sh launchers can run it: macOS strips DYLD_* variables for them, which
# Python_jll would need. Linux uses Python_jll.
python_version = v"3.13.3"

url_prefix = "https://storage.googleapis.com/webassembly/emscripten-releases-builds"
# Upstream ships only Linux (glibc) and macOS. Windows would also need Python, which
# Python_jll doesn't provide there.
archives = [
    Platform("x86_64", "linux"; libc="glibc") => ("linux/$(releases_build)/wasm-binaries.tar.xz", "d5c6c2917fbc1cae1a7d1e581f1c0b2817369dd57f94c7a0d05921476f1a7287"),
    Platform("aarch64", "linux"; libc="glibc") => ("linux/$(releases_build)/wasm-binaries-arm64.tar.xz", "04909913893cf83e5f40f27c2fca886b619b1d762f7ecc0945a1f2c9d453792c"),
    Platform("x86_64", "macos") => ("mac/$(releases_build)/wasm-binaries.tar.xz", "4d069a21f0527ae9e6decccb12933b0a68a0314d66253dee2f9b4a5c9c418613"),
    Platform("aarch64", "macos") => ("mac/$(releases_build)/wasm-binaries-arm64.tar.xz", "b60514308507f64f4138d3c55bdb6979f20222288700fde603dced23b65dd533"),
    Platform("x86_64", "macos") => ("deps/python-$(python_version)-0-macos-x86_64.tar.gz", "d3f30e1b78354d6f74fae951175dc2bd22b386aafeab13edd6ac7c9613b0d33c"),
    Platform("aarch64", "macos") => ("deps/python-$(python_version)-0-macos-arm64.tar.gz", "2b0899d7ade9463b0c909ef23aeea27546a4f412637998d817a49718bc2bac19"),
]

sources = [
    [ArchiveSource("$(url_prefix)/$(path)", sha; unpack_target = triplet(p)) for (p, (path, sha)) in archives]...,
    # Built on the host to precompile the macOS Python's bytecode; Python_jll lacks its version
    ArchiveSource("https://www.python.org/ftp/python/$(python_version)/Python-$(python_version).tar.xz", "40f868bcbdeb8149a3149580bb9bfd407b3321cd48f0be631af955ac92c0e041"),
    FileSource("https://raw.githubusercontent.com/llvm/llvm-project/$(llvm_revision)/LICENSE.TXT", "8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee"; filename = "LICENSE-LLVM.TXT"),
    FileSource("https://raw.githubusercontent.com/WebAssembly/binaryen/$(binaryen_revision)/LICENSE", "64c0d02491e16eced74826440ecd2bcf7722d37fa586faf457b2494293afbffe"; filename = "LICENSE-Binaryen"),
]

script = raw"""
# The unpack directories lack the macOS version suffix of ${target}
cd ${WORKSPACE}/srcdir/${target/darwin*/darwin}
cp -vr install/bin install/lib install/emscripten ${prefix}/.
# Editor tool Emscripten doesn't use; on macOS it links the system libedit
rm -v ${bindir}/clangd
# Emscripten builds its cache (sysroot, system libraries) on first use, in EM_CACHE.
# Upstream's prebuilt cache is partial and would be written to.
rm -rv ${prefix}/emscripten/cache

# The config emsdk writes, with paths relative to it (`$CFGDIR`) to work from the artifact.
# It must exist for EM_* variables such as EM_CACHE to take effect. NODE_JS is unset, so
# Emscripten finds `node` in PATH, where the JLL's executable products put NodeJS_24_jll.
cat > ${prefix}/emscripten/.emscripten <<'EOF'
LLVM_ROOT = '$CFGDIR/../bin'
BINARYEN_ROOT = '$CFGDIR/..'
EOF

# Python would write __pycache__ into the artifact on import. Checked-hash pycs, which it
# validates without writing, avoid that. Upstream's pycs are for another Python version.
find ${prefix}/emscripten -name __pycache__ -prune -exec rm -rv {} +
if [[ ${target} == *-apple-darwin* ]]; then
    # The launchers find `python3` in PATH, which for the JLL's executables includes ${bindir}
    cp -vr python-*/. ${prefix}/.
    install_license ${prefix}/lib/python3.*/LICENSE.txt

    cd ${WORKSPACE}/srcdir/Python-*/
    mkdir build_host && cd build_host
    bb_target=${MACHTYPE} CC=${HOSTCC} ../configure --build=${MACHTYPE} --host=${MACHTYPE}
    make -j${nproc}
    python=${PWD}/python
    # Upstream's stdlib pycs are timestamp-based, which the artifact's file times don't match
    ${python} -m compileall -q -f -o 0 -o 1 -o 2 --invalidation-mode checked-hash ${prefix}/lib/python3.*
else
    python=${host_bindir}/python3
fi
# Skips tests and Python 2 examples, which Emscripten doesn't import
${python} -m compileall -q --invalidation-mode checked-hash \
    -x '/test/|/third_party/ply/(doc|example)/' ${prefix}/emscripten

install_license ${prefix}/emscripten/LICENSE ${WORKSPACE}/srcdir/LICENSE-LLVM.TXT ${WORKSPACE}/srcdir/LICENSE-Binaryen
"""

platforms = expand_cxxstring_abis(unique(first.(archives)))
# NodeJS_24_jll has only cxx11 artifacts on Linux; Emscripten itself doesn't use libstdc++
filter!(p -> cxxstring_abi(p) != "cxx03", platforms)
linux = filter(Sys.islinux, platforms)

products = [
    ExecutableProduct("emcc", :emcc, "emscripten"),
    ExecutableProduct("em++", :emxx, "emscripten"),
    ExecutableProduct("emar", :emar, "emscripten"),
    ExecutableProduct("emranlib", :emranlib, "emscripten"),
    ExecutableProduct("em-config", :em_config, "emscripten"),
    ExecutableProduct("embuilder", :embuilder, "emscripten"),
    ExecutableProduct("llvm-nm", :llvm_nm),
    FileProduct("emscripten/cmake/Modules/Platform/Emscripten.cmake", :emscripten_cmake_toolchain),
]

# On macOS the binaries keep upstream's links to system libraries (libz; libffi etc. in
# Python), for the DYLD_* reason above; the audit reports them as unresolved. The x86_64
# Python's _decimal, _dbm and _gdbm link Homebrew libraries and don't load; Python falls
# back to _pydecimal, and Emscripten doesn't use dbm.
dependencies = [
    # Emscripten needs Node.js >= 18.3 and Python >= 3.10 (tools/shared.py); emsdk ships
    # Node.js 24. Python is pinned to the minor version of the pycs built in the script.
    Dependency("NodeJS_24_jll"; compat="24.18.0"),
    Dependency("Python_jll"; compat="~3.12.14", platforms=linux),
    HostBuildDependency(PackageSpec(; name="Python_jll", version="3.12.15")),
    # libz and libgcc_s, linked by the LLVM and Binaryen executables
    Dependency("Zlib_jll"; compat="1.2.12", platforms=linux),
    Dependency("CompilerSupportLibraries_jll"; compat="1.0.5", platforms=linux),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies; julia_compat="1.10")
