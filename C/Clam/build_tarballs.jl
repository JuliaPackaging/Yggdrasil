# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "llvm.jl"))
include(joinpath(YGGDRASIL_DIR, "platforms", "macos_sdks.jl"))

name = "Clam"
version = v"23.0.0"
llvm_versions = [v"23.1.4+1"]

sources = [
    GitSource("https://github.com/rayegun/clam.git",
              "f25267debba4d38e6f18adfd57c082890fbb878c"),
    GitSource("https://github.com/rayegun/sea-dsa.git",
              "6c7bc8b7f15878f915887488295e70ae4822e319"),
    GitSource("https://github.com/rayegun/llvm-seahorn.git",
              "b2128359418510dc361a58a5fee59021155456cf"),
    GitSource("https://github.com/seahorn/crab.git",
              "b1eeb1a9402ab0664e962f26f89d923f8514284c"),
]

# Bash recipe for building across all platforms
script = raw"""
cd ${WORKSPACE}/srcdir/clam
cmake -B build -S . -GNinja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_CROSSCOMPILING:BOOL=ON \
    -DCMAKE_DISABLE_FIND_PACKAGE_Git=ON \
    -DLLVM_DIR=${prefix}/lib/cmake/llvm \
    -DLLVM_LINK_LLVM_DYLIB=ON \
    -DSEADSA_ROOT=${WORKSPACE}/srcdir/sea-dsa \
    -DSEAHORN_LLVM_SOURCE_DIR=${WORKSPACE}/srcdir/llvm-seahorn \
    -DCRAB_ROOT=${WORKSPACE}/srcdir/crab \
    -DGMP_LIB=${libdir}/libgmp.${dlext} \
    -DCLAM_INCLUDE_TESTS=OFF
# Crab's domain templates peak at ~2 GB RAM per TU; throttle ClamAnalysis to avoid OOM.
ninja -C build -j $(( nproc > 2 ? 2 : nproc )) ClamAnalysis
ninja -C build -j ${nproc} install

# Do not bake BinaryBuilder's build-time sandbox path into `clam_config.py`.
if [[ -f "${bindir}/clam_config.py" ]]; then
    sed -i 's|^llvm_tools_dir = .*|llvm_tools_dir = ""|' "${bindir}/clam_config.py"
fi

rm -f "${prefix}/README.md" "${prefix}/LICENSE"

install_license ${WORKSPACE}/srcdir/clam/LICENSE
install_license ${WORKSPACE}/srcdir/llvm-seahorn/LICENSE.TXT
"""

# LLVM 23 headers require macOS SDK >= 11.0.
sources, script = require_macos_sdk("11.0", sources, script)

# 64-bit Unix platforms with C++11 string ABI.
platforms = expand_cxxstring_abis(supported_platforms())
filter!(p -> cxxstring_abi(p) == "cxx11", platforms)
filter!(p -> !Sys.iswindows(p), platforms)
filter!(p -> nbits(p) == 64, platforms)
filter!(p -> arch(p) != "riscv64", platforms)
filter!(p -> !(Sys.isfreebsd(p) && arch(p) == "aarch64"), platforms)

products = [
    ExecutableProduct("clam", :clam),
    ExecutableProduct("clam-pp", :clam_pp),
    ExecutableProduct("clam-diff", :clam_diff),
    ExecutableProduct("seaopt", :seaopt),
    ExecutableProduct("seadsa", :seadsa),
    FileProduct("bin/clam.py", :clam_py),
]

augment_platform_block = """
    using Base.BinaryPlatforms
    $(LLVM.augment)
    augment_platform!(platform::Platform) = augment_llvm!(platform)
"""

builds = []
for llvm_version in llvm_versions, llvm_assertions in (false, true)
    llvm_name = llvm_assertions ? "LLVM_full_assert_jll" : "LLVM_full_jll"
    libllvm_compat = "$(llvm_version.major).$(llvm_version.minor).$(llvm_version.patch)"
    dependencies = [
        BuildDependency(PackageSpec(name=llvm_name, version=llvm_version)),
        RuntimeDependency("libLLVM_jll"; compat=libllvm_compat),
        BuildDependency("boost_jll"),
        Dependency("GMP_jll"; compat="6.2.1"),
        Dependency("Zstd_jll"),
        Dependency("Zlib_jll"),
        Dependency("CompilerSupportLibraries_jll"),
    ]

    for platform in platforms
        augmented_platform = deepcopy(platform)
        augmented_platform[LLVM.platform_name] = LLVM.platform(llvm_version, llvm_assertions)

        should_build_platform(triplet(augmented_platform)) || continue
        push!(builds, (;
            dependencies,
            platforms=[augmented_platform],
        ))
    end
end

non_platform_ARGS = filter(arg -> startswith(arg, "--"), ARGS)
non_reg_ARGS = filter(arg -> arg != "--register", non_platform_ARGS)

for (i, build) in enumerate(builds)
    build_tarballs(i == lastindex(builds) ? non_platform_ARGS : non_reg_ARGS,
                   name, version, sources, script,
                   build.platforms, products, build.dependencies;
                   preferred_gcc_version=v"10", preferred_llvm_version=v"18",
                   julia_compat="1.14",
                   augment_platform_block)
end
