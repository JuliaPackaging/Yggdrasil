# Note that this script can accept some limited command-line arguments, run
# `julia build_tarballs.jl --help` to see a usage message.
using BinaryBuilder, Pkg
using Base.BinaryPlatforms: arch, os, tags

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "fancy_toys.jl"))

name = "libigc"
version = v"2.41.5"

# IGC depends on LLVM, a custom Clang, and a Khronos tool. Instead of building these pieces
# separately, taking care to match versions and apply Intel-specific patches where needed
# (i.e. we can't re-use Julia's LLVM_jll) collect everything here and perform a monolithic,
# in-tree build with known-good versions.

# Collection of sources required to build IGC
# NOTE: these hashes are taken from the release notes in GitHub,
#       https://github.com/intel/intel-graphics-compiler/releases.
#
#       however, it seems like their Ubuntu build instrictions,
#       as well as the CI build infrastructure, uses way newer
#       sources, directly checking out upstream branches
#       see https://github.com/intel/intel-graphics-compiler/blob/master/documentation/build_ubuntu.md
#
#       only the SPIRV-Tools and SPIRV-Headers versions are hard-coded,
#       see https://github.com/intel/intel-graphics-compiler/blob/master/.github/workflows/build-IGC.yml
#
sources = [
    GitSource("https://github.com/intel/intel-graphics-compiler.git", "f05f218e6f0b888823c5678e1f64e91e597ea2dc" #= tag v2.41.5 =#),
    GitSource("https://github.com/intel/opencl-clang.git", "b953eceebb0abc6ea954a14545420e3f97540a77" #= branch ocl-open-220 =#),
    # llvm_release_220 with KhronosGroup/SPIRV-LLVM-Translator#3997, so that OpUMulExtended
    # calls the unsigned overloads IGC defines (intel/intel-graphics-compiler#432)
    GitSource("https://github.com/KhronosGroup/SPIRV-LLVM-Translator.git", "c8b2bee8bd90cd2c9045bc140746ffae6a501303" #= branch llvm_release_220 =#),
    GitSource("https://github.com/KhronosGroup/SPIRV-Tools.git", "f80351511e9c4672e284842c7b124315c511078a" #= main =#),
    GitSource("https://github.com/KhronosGroup/SPIRV-Headers.git", "575b6512579ebde466ed3dfc04e413439d14d95d"), #= main =#
    GitSource("https://github.com/intel/vc-intrinsics.git", "27f7c4f34738f5eaf7a045b77edf8d9e034443d8" #= tag v0.25.0 =#),
    GitSource("https://github.com/llvm/llvm-project.git", "ca7933e47d3a3451d81e72ac174dcb5aa28b59d1" #= tag llvmorg-22.1.8 =#),
    # patches
    DirectorySource("./bundled"),
]

# Bash recipe for building across all platforms
function get_script(; debug::Bool)
    script = raw"""
        apk add py3-mako py3-yaml binutils
        # Need newer CMake (>3.22.1), so use the JLL packaged one
        apk del cmake

        # Build the IGC

        # the build system uses git
        export HOME=$(pwd)
        git config --global user.name "Binary Builder"
        git config --global user.email "your@email.com"

        # move everything in places where it will get detected by the IGC build system
        mv opencl-clang llvm-project/llvm/projects/opencl-clang
        mv SPIRV-LLVM-Translator llvm-project/llvm/projects/llvm-spirv

        # GCC 11 can't resolve llvm::for_each over unordered_set ranges in C++20 mode
        atomic_patch -p0 patches/fix-iterator-ambiguity.patch
        # Don't put overflowing word/byte integer results in the accumulator
        # https://github.com/JuliaGPU/oneAPI.jl/issues/670
        atomic_patch -p0 patches/narrow-int-acc-dst.patch
        # Don't erase PromoteSubByte's replacements of loop-carried i1 values
        # https://github.com/JuliaGPU/oneAPI.jl/issues/678
        atomic_patch -p0 patches/promote-sub-byte-visit.patch
        # Don't leave PHIs of with.overflow results pointing at the erased intrinsic
        # https://github.com/JuliaGPU/oneAPI.jl/issues/691
        atomic_patch -p0 patches/legalization-overflow-phi.patch
        # Don't merge reads of input variables that are redefined in the kernel
        atomic_patch -p0 patches/merge-scalars-redefined-input.patch
        # Don't let RA place a byte destination at byte 3 of a dword on Gen12LP
        # https://github.com/intel/intel-graphics-compiler/issues/456
        atomic_patch -p0 patches/byte-dst-root-align.patch
        # Don't let spill offsets wrap around in HWord scratch messages on Gen12LP
        # https://github.com/intel/intel-graphics-compiler/issues/469
        atomic_patch -p0 patches/hword-scratch-limit.patch
        # Don't run the post-RA spill/fill propagation on OWord spills, which it can't tell apart
        # https://github.com/intel/intel-graphics-compiler/issues/471
        atomic_patch -p0 patches/oword-spill-propagation.patch
        # Address OWord spills and fills of indirect operands at the spilled variable's slot
        # https://github.com/intel/intel-graphics-compiler/issues/472
        atomic_patch -p0 patches/oword-spill-indirect.patch
        # Lower 64-bit llvm.ctpop, which InstCombine creates from (x & (x - 1)) == 0
        # https://github.com/intel/intel-graphics-compiler/issues/487
        atomic_patch -p0 patches/ctpop-i64.patch
        # Round bfloat16 arithmetic results to nearest, not toward zero
        # https://github.com/JuliaGPU/oneAPI.jl/issues/783
        atomic_patch -p0 patches/bf-dst-rounding.patch
        # Don't apply float source modifiers to the bits of a bfloat16 value
        atomic_patch -p0 patches/bf-to-f-src-modifier.patch
        # Report kernel inputs that exceed the register file instead of asserting in vISA
        # https://github.com/intel/intel-graphics-compiler/issues/497 (Gen12LP)
        # https://github.com/intel/intel-graphics-compiler/issues/512 (PVC)
        atomic_patch -p0 patches/skip-visa-after-error.patch
        # Report kernels that compile in no SIMD size instead of leaving them out of the binary
        atomic_patch -p0 patches/no-simd-size-error.patch
        # Fail the build instead of asserting when kernel inputs leave no room for register allocation
        # https://github.com/intel/intel-graphics-compiler/issues/514
        atomic_patch -p0 patches/inputs-fill-register-file.patch
        # https://reviews.llvm.org/D64388
        sed -i '/add_subdirectory/i add_definitions(-D__STDC_FORMAT_MACROS)' intel-graphics-compiler/external/llvm/llvm.cmake

        # Avoid "No space left on device"
        mkdir -p tmpdir
        export TMPDIR=$(pwd)/tmpdir
        export CCACHE_TEMPDIR=$(pwd)/tmpdir

        cd intel-graphics-compiler
        install_license LICENSE.md

        CMAKE_FLAGS=()

        # Select a build type
        CMAKE_FLAGS+=(-DCMAKE_BUILD_TYPE=""" * (debug ? "Debug" : "Release") * raw""")

        # Install things into $prefix
        CMAKE_FLAGS+=(-DCMAKE_INSTALL_PREFIX=${prefix})

        # IGC's CMake still defaults to LLVM 17, but releases are built against the LLVM in
        # their Dependencies revisions table
        CMAKE_FLAGS+=(-DIGC_OPTION__LLVM_PREFERRED_VERSION=22.1.8)

        # NOTE: igc currently can't cross compile due to a variety of issues:
        # - https://github.com/intel/intel-graphics-compiler/issues/131
        # - https://github.com/intel/opencl-clang/issues/91
        CMAKE_FLAGS+=(-DCMAKE_CROSSCOMPILING:BOOL=OFF)

        # Explicitly use our cmake toolchain file
        CMAKE_FLAGS+=(-DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN})

        # Silence developer warnings
        CMAKE_FLAGS+=(-Wno-dev)

        cmake -B build -S . -GNinja ${CMAKE_FLAGS[@]}
        ninja -C build -j ${nproc} install

        # IGC's build system is stupid and always generates debug symbols,
        # assuming you run `strip` afterwards
        if """ * (debug ? "false" : "true") * raw"""; then
            find ${libdir} ${bindir} -type f -exec strip -s {} \;
        else
            # to reduce the JLL size, always remove debug symbols of uninteresting files
            strip -s ${libdir}/libigdfcl.so*
            strip -s ${libdir}/libopencl-clang.so*
            strip -s ${bindir}/lld
        fi
        """
end

# These are the platforms we will build for by default, unless further
# platforms are passed in on the command line
platforms = [
    Platform("x86_64", "linux", libc="glibc"),
]
platforms = expand_cxxstring_abis(platforms)

# The products that we will ensure are always built
products = [
    ExecutableProduct(["iga32", "iga64"], :iga),
    LibraryProduct(["libiga32", "libiga64"], :libiga),
    LibraryProduct("libigc", :libigc),
    # OpenCL support
    # XXX: put this in a separate JLL once we have JuliaPackaging/BinaryBuilder.jl#778
    #      (can't remove OpenCL support as it's used during build of NEO_jll)
    LibraryProduct("libigdfcl", :libigdfcl),
    LibraryProduct("libopencl-clang", :libopencl_clang),
]

# Dependencies that must be installed before this package can be built
dependencies = [
    # CMake 4 rejects the cmake_minimum_required of the bundled SPIRV-Tools
    HostBuildDependency(PackageSpec(; name="CMake_jll", version="3.31.9")),
]

augment_platform_block = raw"""
    using Base.BinaryPlatforms

    # Can't use Preferences since we might be running this very early with a non-existing Manifest
    libigc_jll_uuid = Base.UUID("94295238-5935-5bd7-bb0f-b00942e9bdd5")
    const preferences = Base.get_preferences(libigc_jll_uuid)
    Base.record_compiletime_preference(libigc_jll_uuid, "debug")
    const debug_preference = if haskey(preferences, "debug")
        if isa(preferences["debug"], Bool)
            preferences["debug"]
        elseif isa(preferences["debug"], String)
            parsed = tryparse(Bool, preferences["debug"])
            if parsed === nothing
                @error "Debug preference is not valid; expected a boolean, but got '$(preferences["debug"])'"
                nothing
            else
                parsed
            end
        else
            @error "Debug preference is not valid; expected a boolean, but got '$(preferences["debug"])'"
            nothing
        end
    else
        nothing
    end

    function augment_platform!(platform::Platform)
        platform["debug"] = string(something(debug_preference, false))
        return platform
    end"""

for platform in platforms, debug in (false, true)
    # XXX: make this more convenient in Base
    tag_kwargs = Dict(Symbol(key) => value for (key, value) in tags(platform))
    tag_kwargs[:debug] = string(debug)
    delete!(tag_kwargs, :os)
    delete!(tag_kwargs, :arch)
    augmented_platform = Platform(arch(platform), os(platform); tag_kwargs...)
    should_build_platform(triplet(augmented_platform)) || continue

    # IGC only supports Ubuntu 18.04+, which uses GCC 7.4.
    # GCC <9 triggers: https://gcc.gnu.org/bugzilla/show_bug.cgi?id=86678 (for debug)
    build_tarballs(ARGS, name, version, sources, get_script(; debug), [augmented_platform],
                   products, dependencies; preferred_gcc_version=v"11", augment_platform_block,
                   julia_compat = "1.10", lock_microarchitecture=false)
end

