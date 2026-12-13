using BinaryBuilder2
using BinaryBuilder2: BuildTargetSpec, gcc_platform, get_target_spec_by_name, get_default_target_spec,
                      default_build_spec_generator

# Download URLs for GNU release tarballs (`path` is relative to `gnu/`), and for the
# prerequisites in GCC's `infrastructure` directory, tried in order.
gnu_urls(path) = ["https://mirrors.kernel.org/gnu/$(path)",
                  "https://ftp.gnu.org/gnu/$(path)",
                  "https://ftpmirror.gnu.org/$(path)"]
gcc_release_urls(version) = [gnu_urls("gcc/gcc-$(version)/gcc-$(version).tar.xz");
                             "https://sourceware.org/pub/gcc/releases/gcc-$(version)/gcc-$(version).tar.xz"]
gcc_infrastructure_urls(file) = ["https://gcc.gnu.org/pub/gcc/infrastructure/$(file)",
                                 "https://sourceware.org/pub/gcc/infrastructure/$(file)",
                                 "https://libisl.sourceforge.io/$(file)"]

# GCC cross and native compilers for C, C++ and Fortran, the compilers behind
# `CToolchain(; vendor=:gcc)` and `FortranToolchain`.  Each build is split into these JLLs:
# - `GCC_jll`: the C and C++ compilers, for the `CrossPlatform(host => target)`
# - `GFortran_jll`: the `gfortran` driver and the `f951` compiler proper, for the
#   `CrossPlatform(host => target)`
# - `GCC_link_tools_jll`: the link and LTO programs that both of the above run
#   (see `gcc_link_tools_spec()`)
# - `LibStdCxx_jll`: the target's C++ headers and `libstdc++`
# - `GCC_support_libraries_jll`: the target's other runtime libraries (`libgcc_s`,
#   `libgomp`, `libatomic`, `libssp`, `libquadmath`, ...)
# - `LibGFortran_jll`: the target's `libgfortran`, Fortran modules (`finclude`) and
#   `libcaf_single`, tagged with the target's `libgfortran_version`
# - `GCC_crt_objects_jll`: the target's `libgcc.a` and `crt*.o` startup objects
# C, C++ and Fortran are built together because `libgomp` contains the code of its `openacc`
# Fortran module only when GCC is configured with Fortran.
# The four target JLLs are identical for every host, so their artifacts are keyed by the
# target platform alone.  One more build provides only `LibStdCxx_jll`, a MemorySanitizer
# `libstdc++` for `x86_64-linux-gnu-sanitize+memory` (GCC 14 only).
# Each `GCC@<version>/build_tarballs.jl` builds one GCC version from these pieces.

const gcc_script_base = raw"""
# GCC cannot build with MemorySanitizer; this target builds only libstdc++, with clang
if [[ "${bb_full_target}" == *-sanitize+memory* ]]; then
    source ${WORKSPACE}/srcdir/bundled/libstdcxx_sanitized.sh
    exit 0
fi

cd ${WORKSPACE}/srcdir

# `gcc_version` and `lib64` are also used by the extraction scripts and product paths
gcc_version="$(echo gcc-* | cut -d- -f2)"
# Without multilib, GCC installs riscv64 target libraries into `lib`
if [[ "${target}" != *mingw* ]] && [[ "${target}" != *darwin* ]] && [[ "${target}" != *freebsd* ]] && [[ "${target}" != riscv64-* ]]; then
    lib64="lib${target_nbits%32}"
else
    lib64="lib"
fi

# Force everything to default to cross compiling; this avoids differences
# in behavior between when we target our own triplet
for f in $(find . -name configure); do
    sed -i.bak -e 's&cross_compiling=no&cross_compiling=yes&g' "${f}"
    sed -i.bak -e 's&is_cross_compiler=no&is_cross_compiler=yes&g' "${f}"
done

GCC_CONF_ARGS=()

## Architecture-dependent arguments
# Choose a default arch, and on arm*hf targets, pass `--with-float=hard` explicitly
if [[ "${target}" == arm*hf ]]; then
    # We choose the armv6 arch by default for compatibility
    GCC_CONF_ARGS+=( --with-float=hard --with-arch=armv6 --with-fpu=vfp )
elif [[ "${target}" == x86_64* ]]; then
    GCC_CONF_ARGS+=( --with-arch=x86-64 )
elif [[ "${target}" == i686* ]]; then
    GCC_CONF_ARGS+=( --with-arch=pentium4 )
elif [[ "${target}" == riscv64* ]]; then
    GCC_CONF_ARGS+=( --with-arch=rv64gc --with-abi=lp64d )
fi

# We need a `c++filt` for libstdc++ generation.  Make sure it's named appropriately:
mkdir -p /usr/local/bin
ln -s "$(which "${HOST_CXXFILT}")" /usr/local/bin/c++filt

## OS-dependent arguments
if [[ "${target}" == *-musl* ]]; then
    GCC_CONF_ARGS+=( --disable-libssp --disable-libmpx --disable-libmudflap )
    GCC_CONF_ARGS+=( --disable-libsanitizer --disable-symvers --enable-clocale=generic )
    export libat_cv_have_ifunc=no
    export ac_cv_have_decl__builtin_ffs=yes

elif [[ "${target}" == *-mingw* ]]; then
    # On mingw, we need to explicitly enable openmp
    GCC_CONF_ARGS+=( --enable-libgomp )

    # Target msvcrt, like our Mingw build
    GCC_CONF_ARGS+=( --with-default-msvcrt=msvcrt )

    # Match BB1's libstdc++ ABI, which does not use emutls (GCC <= 15 has no native TLS on Windows)
    GCC_CONF_ARGS+=( --disable-tls )

    # Mingw just always looks in `mingw/` instead of `usr/`, so we symlink it:
    mkdir -p ${host_prefix}/${target}
    ln -s . ${target_prefix}/${target}/mingw
    if [[ "${host}" == *-mingw* ]]; then
        ln -s . ${host_prefix}/${target}/mingw
    fi

elif [[ "${target}" == *-darwin* ]]; then
    GCC_CONF_ARGS+=( --enable-plugin )

    # The new compiler (`xgcc`) builds the target libraries for the macOS version in
    # MACOSX_DEPLOYMENT_TARGET.  These are BinaryBuilderToolchains' default deployment targets.
    if [[ "${target}" == x86_64-* ]]; then
        export MACOSX_DEPLOYMENT_TARGET=10.10
    else
        export MACOSX_DEPLOYMENT_TARGET=11.0
    fi

    # GCC ignores the SDK's availability annotations, so tell it not to use functions that
    # macOS 10.10 doesn't have: `clock_gettime` and `mkostemp` are available from macOS 10.12,
    # `utimensat` from macOS 10.13 and `aligned_alloc` from macOS 10.15.
    export ac_cv_func_clock_gettime=no
    export ac_cv_func_mkostemp=no
    export ac_cv_func_aligned_alloc=no
    export glibcxx_cv_utimensat=no

    # Without `-sdk_version`, ld64 leaves LC_BUILD_VERSION's SDK version of the runtime
    # dylibs (libstdc++, libgcc_s, ...) unset, which macOS 26's stricter dyld rejects.
    export LDFLAGS_FOR_TARGET="${LDFLAGS_FOR_TARGET:-} -Wl,-sdk_version,11.0"

elif [[ "${target}" == *-freebsd ]]; then
    # GCC needs the FreeBSD version in the target triplet
    target_suffix="${FREEBSD_TARGET_SDK}"
fi

# Get rid of version numbers at the end of GCC deps
cd $WORKSPACE/srcdir/gcc-*/
for proj in mpfr mpc isl gmp; do
    if [[ -d $(echo ${proj}-*) ]]; then
        echo "Moving $(echo ${proj}-*) -> ${proj}"
        mv ${proj}-* ${proj}
    fi
done

for p in ${WORKSPACE}/srcdir/bundled/patches/gcc-*.patch; do
    atomic_patch -p1 "${p}"
done

# Build in separate directory
mkdir -p $WORKSPACE/srcdir/gcc_build
cd $WORKSPACE/srcdir/gcc_build

# Force `make` to use `/bin/true` instead of `makeinfo` so that we don't
# die while failing to build docs.
MAKEVARS=( MAKEINFO=true )

for TOOL in CC CPP CXX AS AR NM LD RANLIB; do
    unset "${TOOL}"
    BUILD_NAME="BUILD_${TOOL}"
    export ${TOOL}_FOR_BUILD=${!BUILD_NAME}
    TARGET_NAME="TARGET_${TOOL}"
    if [[ -v "${TARGET_NAME}" ]]; then
        export ${TOOL}_FOR_TARGET=${!TARGET_NAME}

        # These target tool autodetections do not work
        export ac_cv_path_${TOOL}_FOR_TARGET=${!TARGET_NAME}
    fi
done

# libcc1 fails with an error about `-rdynamic` unless we define this
if [[ -v "NM_FOR_TARGET" ]]; then
    export gcc_cv_nm="${NM_FOR_TARGET}"
fi

# Make sure the tools that GCC itself wants to use ("ld", "as", "dsymutil") are available
# not just as "host-ld" or "host-as", etc... Otherwise, the `collect2` we generate looks
# for these names.  This results in e.g. `--with-ld=/opt/.../x86_64-linux-gnu-ld`
for TOOL in LD AS DSYMUTIL; do
    if [[ -v "TARGET_${TOOL}" ]]; then
        tool="$(tr '[:upper:]' '[:lower:]' <<<"${TOOL}")"
        GCC_CONF_ARGS+=( --with-${tool}="$(which "${target}-${tool}")" )
    fi
done
# `collect2` is useless without `--with-ld` and `--with-as`, so fail early without them
[[ "${GCC_CONF_ARGS[@]}" == *--with-ld=* ]]
[[ "${GCC_CONF_ARGS[@]}" == *--with-as=* ]]

$WORKSPACE/srcdir/gcc-*/configure \
    --prefix="${host_prefix}" \
    --build="${build}" \
    --host="${host}" \
    --target="${target}${target_suffix:-}" \
    --disable-multilib \
    --disable-bootstrap \
    --disable-werror \
    --enable-threads=posix \
    --enable-languages=c,c++,fortran \
    --with-build-sysroot="${target_prefix}/${target}" \
    --with-sysroot="${host_prefix}/${target}" \
    --program-prefix="${target}-" \
    ${GCC_CONF_ARGS[@]}

# A compiler that doesn't run on the build machine (a Canadian cross) can't build its own
# target libraries, and the bootstrap GCC may be too old to build them.  Those are the same
# for every host, so only the compiler and its host-side libraries are built there, and the
# target libraries come from the build of this target on the build machine.
config_sub="$(echo $WORKSPACE/srcdir/gcc-*/config.sub)"
if [[ "$(${config_sub} "${host}")" == "$(${config_sub} "${build}")" ]]; then
    make -j${nproc} "${MAKEVARS[@]}"
    make install "${MAKEVARS[@]}"
else
    make -j${nproc} all-host "${MAKEVARS[@]}"
    make install-host "${MAKEVARS[@]}"
fi

# Strip the debug info from the compiler (drivers, `cc1*`, `lto1` and the LTO plugin), which
# is most of its size.  `-S` keeps the symbols that GCC plugins link against.  The target
# libraries in `${prefix}/${target}` and `lib/gcc/${target}` keep theirs.
is_object_file() {
    case "$(head -c4 "${1}" | od -An -tx1 | tr -d ' \n')" in
        # ELF, Mach-O (64-bit, 32-bit, universal), PE
        7f454c46|cffaedfe|cefaedfe|cafebabe|4d5a*) return 0 ;;
    esac
    return 1
}
for f in $(find ${prefix}/bin ${prefix}/libexec -type f); do
    if is_object_file "${f}"; then
        ${HOST_STRIP} -S "${f}"
    fi
done

# Remove misleading libtool archives
rm -f ${prefix}/${target}/lib*/*.la

# Remove heavy doc directories
rm -rf ${prefix}/share/man

install_license ${WORKSPACE}/srcdir/gcc-*/COPYING*

# The in-tree prerequisites are linked into the compiler; install their notices too,
# prefixed with the project name since several of them are called `COPYING*`
for proj in mpfr mpc isl gmp; do
    for f in ${WORKSPACE}/srcdir/gcc-*/${proj}/{COPYING,COPYRIGHT,LICENSE}*; do
        [[ -f "${f}" ]] || continue
        install -Dvm 644 "${f}" "${prefix}/share/licenses/${SRC_NAME}/${proj}-$(basename "${f}")"
    done
done
"""

"""
    gcc_script(; preamble = "", extra_conf_args = String[], languages = ["c", "c++", "fortran"])

The build script.  `preamble` runs before anything else (except for the MemorySanitizer
`libstdc++` build), e.g. to set compiler flags that an older GCC needs,
`extra_conf_args` are passed to GCC's `configure`, and `languages` are the languages
it enables.
"""
function gcc_script(; preamble::AbstractString = "", extra_conf_args::Vector{<:AbstractString} = String[],
                    languages::Vector{<:AbstractString} = ["c", "c++", "fortran"])
    script = gcc_script_base
    anchor = "--enable-languages=c,c++,fortran "
    @assert occursin(anchor, script)
    script = replace(script, anchor => string("--enable-languages=", join(languages, ","), " "); count=1)
    if !isempty(preamble)
        anchor = "\ncd \${WORKSPACE}/srcdir\n"
        @assert occursin(anchor, script)
        script = replace(script, anchor => string("\n", preamble, anchor); count=1)
    end
    if !isempty(extra_conf_args)
        anchor = "\n\$WORKSPACE/srcdir/gcc-*/configure"
        @assert occursin(anchor, script)
        script = replace(script, anchor => string("\nGCC_CONF_ARGS+=( ", join(extra_conf_args, " "), " )", anchor); count=1)
    end
    return script
end

# Cross compilers from each host to every target, plus a native compiler for each target.
# The compilers for hosts other than x86_64-linux-gnu are Canadian crosses: they can't run
# on the build machine, so they build no target libraries, and the target JLLs come from the
# x86_64-linux-gnu-hosted build of each target.
host_platforms = [
    Platform("x86_64", "linux"),
    Platform("aarch64", "linux"),
]
gcc_platforms(target_platforms = supported_platforms()) = vcat(
    [CrossPlatform(host => target) for host in host_platforms, target in target_platforms if host != target][:],
    [CrossPlatform(target => target) for target in target_platforms],
)

gcc_products = [
    FileProduct("bin", :bindir),
    ExecutableProduct("\${target}-gcc", :gcc),
    ExecutableProduct("\${target}-g++", :gxx),
    ExecutableProduct("\${target}-gfortran", :gfortran),
]

# GCC is built for `host` with the bootstrap GCC, against the target's C library (and, on
# Linux, kernel headers), which is installed into `${target_prefix}/${target}` as GCC's
# build sysroot.  The target libraries are built with the new compiler (`xgcc`).
function gcc_build_spec_generator(host, platform)
    if sanitize(platform.target) == "memory"
        # The sanitized libstdc++ is built before any sanitized C++ runtime exists, so its
        # configure checks link against the plain libstdc++.
        return default_build_spec_generator(;
            target_toolchains = [CToolchain(; vendor=:clang, compiler_runtime=:libgcc, cxx_runtime=:unsanitized_libstdcxx)],
            host_toolchains = [CToolchain(), CMakeToolchain(), HostToolsToolchain()],
        )(host, platform.target)
    end
    target_str = triplet(gcc_platform(platform.target))

    BBT = BinaryBuilder2.BinaryBuilderToolchains
    target_sources = JLLSource[]
    if os(platform.target) == "linux"
        push!(target_sources, JLLSource("LinuxKernelHeaders_jll", platform.target;
                                        version=v"6.9.1", target=joinpath(target_str, "usr")))
    end
    if libc(platform.target) == "glibc"
        glibc_version = BBT.oldest_glibc_version(platform.target)
        push!(target_sources, JLLSource("Glibc_jll", platform.target;
                                        version=BBT.glibc_jll_versionspec(glibc_version),
                                        target=target_str))
    elseif libc(platform.target) == "musl"
        push!(target_sources, JLLSource("Musl_jll", platform.target; version=v"1.2.7", target=target_str))
    elseif Sys.iswindows(platform.target)
        push!(target_sources, JLLSource("Mingw_jll", platform.target; version=v"11.0.1", target=target_str))
    elseif Sys.isapple(platform.target)
        # The SDK has artifacts only for its own macOS version, and serves every older
        # deployment target
        push!(target_sources, JLLSource("macOSSDK_jll", BBT.macos_sdk_platform(platform.target);
                                        version=v"11.1.1", target=target_str))
    elseif Sys.isfreebsd(platform.target)
        push!(target_sources, JLLSource("FreeBSDSysroot_jll", platform.target; version=v"14.1.0", target=target_str))
    else
        throw(ArgumentError("Don't know how to install libc sources for $(triplet(platform.target))"))
    end

    return [
        BuildTargetSpec(
            "build",
            CrossPlatform(host => host),
            [CToolchain(; vendor=:gcc_bootstrap, lock_microarchitecture=false), HostToolsToolchain()],
            [],
            [],
            Set([:native]),
        ),
        BuildTargetSpec(
            "host",
            CrossPlatform(host => platform.host),
            [CToolchain(; vendor=:gcc_bootstrap, lock_microarchitecture=false)],
            [],
            [],
            Set([:default]),
        ),
        BuildTargetSpec(
            "target",
            CrossPlatform(host => platform.target),
            [CToolchain(; vendor=:gcc_bootstrap, lock_microarchitecture=false)],
            target_sources,
            [],
            Set{Symbol}(),
        ),
    ]
end

function gcc_extract_spec_generator(build::BuildConfig, platform::AbstractPlatform)
    if sanitize(platform.target) == "memory"
        return libstdcxx_sanitized_extract_specs(build, platform)
    end
    gcc_crt_object_names = ["libgcc.a"]
    if Sys.isapple(platform.target)
        append!(gcc_crt_object_names, ["crttms.o", "crt3.o"])
    else
        append!(gcc_crt_object_names, ["crtbegin.o", "crtend.o"])
    end
    gcc_crt_object_products = [
        FileProduct([string(raw"lib/gcc/${target}/${gcc_version}/", name)],
                    Symbol(replace(name, "." => "_"))) for name in gcc_crt_object_names
    ]

    # GCC links the macOS SDK's `/usr/lib/libiconv.2.dylib`: libstdc++ (and the
    # sanitizer runtimes) when targeting macOS, and the compiler itself when running on it
    macos_audit_config = AuditConfig(; extra_system_libraries = ["libiconv.2.dylib"])
    target_audit_config = Sys.isapple(platform.target) ? macos_audit_config : nothing
    host_audit_config = Sys.isapple(platform.host) ? macos_audit_config : nothing

    host_spec = get_target_spec_by_name(build, "host")
    gcc_spec = ExtractSpec(
        raw"""
        # Everything not extracted into the target JLLs
        extract ${prefix}/**
        rm -rf ${extract_dir}/${target}/include
        rm -rf ${extract_dir}/${target}/${lib64}
        # Except for the plugin headers, which describe the host GCC runs on
        # (`GCC_crt_objects` is per target only, so it can't carry them)
        plugin_dir=lib/gcc/${target}/${gcc_version}/plugin
        if [[ -d ${extract_dir}/${plugin_dir} ]]; then
            mv ${extract_dir}/${plugin_dir} ${extract_dir}/gcc_plugin
        fi
        rm -rf ${extract_dir}/lib/gcc
        if [[ -d ${extract_dir}/gcc_plugin ]]; then
            mkdir -p $(dirname ${extract_dir}/${plugin_dir})
            mv ${extract_dir}/gcc_plugin ${extract_dir}/${plugin_dir}
        fi
        # The link and LTO programs go into `GCC_link_tools`
        for tool in collect2 lto-wrapper lto1 liblto_plugin; do
            rm -rf ${extract_dir}/libexec/gcc/${target}/${gcc_version}/${tool}*
        done
        # The Fortran compiler goes into `GFortran`
        rm -f ${extract_dir}/bin/*-gfortran*
        rm -f ${extract_dir}/libexec/gcc/${target}/${gcc_version}/f951*
        """,
        [
            ExecutableProduct("\${target}-gcc", :gcc),
            ExecutableProduct("\${target}-g++", :gxx),
        ],
        host_spec;
        # `GCC` doesn't depend on the target JLLs: they are not `CrossPlatform`s,
        # so JLLPrefixes would not install them alongside it anyway.
        jll_name = "GCC",
        platform,
        audit_config = host_audit_config,
    )

    link_tools_spec = gcc_link_tools_spec(host_spec, platform, host_audit_config)
    gfortran_specs = gfortran_extract_spec_generator(build, platform)

    # A Canadian cross builds no target libraries (see the build script)
    build_machine = get_target_spec_by_name(build, "build").platform.target
    if triplet(gcc_platform(platform.host)) != triplet(gcc_platform(build_machine))
        return ExtractSpec[gcc_spec, link_tools_spec, gfortran_specs...]
    end

    return ExtractSpec[
        ExtractSpec(
            raw"""
            extract ${prefix}/${target}/include
            extract ${prefix}/${target}/${lib64}/libstdc++*
            """,
            [
                FileProduct([raw"${target}/include/c++/${gcc_version}/iostream"], :iostream),
                FileProduct([raw"${target}/${lib64}/libstdc++.a"], :libstdcxx_a),
                # Julia runs with its own libstdc++ loaded, so don't load a second one into it
                LibraryProduct([raw"${target}/${lib64}/libstdc++"], :libstdcxx; dont_dlopen=true),
            ],
            host_spec;
            jll_name = "LibStdCxx",
            platform = platform.target,
            audit_config = target_audit_config,
        ),
        ExtractSpec(
            raw"""
            extract ${prefix}/${target}/${lib64}
            # `libstdc++` goes into `LibStdCxx` and `libgfortran` into `LibGFortran`
            rm -f ${extract_dir}/${target}/${lib64}/libstdc++*
            rm -f ${extract_dir}/${target}/${lib64}/libgfortran*
            """,
            [
                LibraryProduct([
                        # On Linux, `libgcc_s.so` is a linker script, not the library
                        raw"${target}/${lib64}/libgcc_s.so.1",
                        raw"${target}/${lib64}/libgcc_s",
                        # Windows names of libgcc_s
                        raw"${target}/${lib64}/libgcc_s_seh",
                        raw"${target}/${lib64}/libgcc_s_sjlj",
                    ],
                    :libgcc_s
                ),
            ],
            host_spec;
            jll_name = "GCC_support_libraries",
            platform = platform.target,
            audit_config = target_audit_config,
        ),
        ExtractSpec(
            raw"""
            extract ${prefix}/lib/gcc/${target}/${gcc_version}
            # The plugin headers describe the host GCC runs on, they go with `GCC`
            rm -rf ${extract_dir}/lib/gcc/${target}/${gcc_version}/plugin
            # The Fortran modules and coarray library go into `LibGFortran`
            rm -rf ${extract_dir}/lib/gcc/${target}/${gcc_version}/finclude
            rm -f ${extract_dir}/lib/gcc/${target}/${gcc_version}/libcaf_single*
            """,
            gcc_crt_object_products,
            host_spec;
            jll_name = "GCC_crt_objects",
            platform = platform.target,
        ),
        gcc_spec,
        link_tools_spec,
        gfortran_specs...,
    ]
end

"""
    gcc_link_tools_spec(host_spec, platform::CrossPlatform, audit_config)

The `GCC_link_tools` extraction: the programs that the driver of every GCC language runs to
link (`collect2`) and for link-time optimization (`lto-wrapper`, `lto1`, `liblto_plugin`),
for the `CrossPlatform(host => target)`.  `GCC_jll` leaves them out, so that a compiler for
another language (`GFortran_jll`) can be installed with them alone rather than all of GCC.
The `lto1` and the driver must be of the same GCC version.
"""
function gcc_link_tools_spec(host_spec, platform::CrossPlatform, audit_config)
    return ExtractSpec(
        raw"""
        for tool in collect2 lto-wrapper lto1 liblto_plugin; do
            extract ${prefix}/libexec/gcc/${target}/${gcc_version}/${tool}*
        done
        """,
        [
            # A `FileProduct`, as the programs are not in `bin`; `.exe` for a Windows host.
            # No product for `lto1`, which GCC 6 for macOS lacks.
            FileProduct([
                    raw"libexec/gcc/${target}/${gcc_version}/collect2",
                    raw"libexec/gcc/${target}/${gcc_version}/collect2.exe",
                ],
                :collect2,
            ),
        ],
        host_spec;
        jll_name = "GCC_link_tools",
        platform,
        audit_config,
    )
end

function libstdcxx_sanitized_extract_specs(build::BuildConfig, platform::AbstractPlatform)
    gcc_target = triplet(gcc_platform(platform.target))
    gcc_version = build.src_version
    return ExtractSpec[
        ExtractSpec(
            """
            extract \${prefix}/$(gcc_target)/include
            extract \${prefix}/$(gcc_target)/lib64/libstdc++*
            """,
            [
                FileProduct(["$(gcc_target)/include/c++/$(gcc_version)/iostream"], :iostream),
                FileProduct(["$(gcc_target)/lib64/libstdc++.a"], :libstdcxx_a),
                LibraryProduct(["$(gcc_target)/lib64/libstdc++"], :libstdcxx; dont_dlopen=true),
            ],
            get_default_target_spec(build);
            jll_name = "LibStdCxx",
            platform = platform.target,
        ),
    ]
end

# The products of the `GFortran` extraction
gfortran_products = [
    ExecutableProduct("\${target}-gfortran", :gfortran),
]

"""
    libgfortran_version(gcc_version::VersionNumber)

The `libgfortran` SONAME major version that GCC `gcc_version` ships: 3 up to GCC 6, 4 in
GCC 7 and 5 from GCC 8 on.
"""
libgfortran_version(gcc_version::VersionNumber) =
    gcc_version.major <= 6 ? v"3" : gcc_version.major == 7 ? v"4" : v"5"

"""
    gfortran_extract_spec_generator(build::BuildConfig, platform::AbstractPlatform)

The extractions of what Fortran adds to a GCC build: `GFortran` and, unless it is a Canadian
cross, `LibGFortran`.  `GFortran_jll` is installed with the `GCC_link_tools_jll` of the same
version, which is all it uses of the rest of GCC.
"""
function gfortran_extract_spec_generator(build::BuildConfig, platform::AbstractPlatform)
    # `libgfortran` links `libquadmath` (where the target has it) and `libgcc_s`, which are in
    # `GCC_support_libraries_jll`.  The toolchain always installs the two together.  On
    # macOS, the compiler and `libgfortran` also link the SDK's `libiconv` (see
    # `gcc_extract_spec_generator()`).
    libquadmath = ["libquadmath.so.0", "libquadmath.0.dylib", "libquadmath-0.dll"]
    macos_libs(p) = Sys.isapple(p) ? ["libiconv.2.dylib"] : String[]
    target_audit_config = AuditConfig(; extra_system_libraries = [libquadmath; macos_libs(platform.target)])
    host_audit_config = Sys.isapple(platform.host) ? AuditConfig(; extra_system_libraries = macos_libs(platform.host)) : nothing
    host_spec = get_target_spec_by_name(build, "host")
    gfortran_spec = ExtractSpec(
        raw"""
        extract ${prefix}/bin/${target}-gfortran*
        extract ${prefix}/libexec/gcc/${target}/${gcc_version}/f951*
        """,
        gfortran_products,
        host_spec;
        jll_name = "GFortran",
        platform,
        audit_config = host_audit_config,
    )

    # A Canadian cross builds no target libraries (see the build script)
    build_machine = get_target_spec_by_name(build, "build").platform.target
    if triplet(gcc_platform(platform.host)) != triplet(gcc_platform(build_machine))
        return ExtractSpec[gfortran_spec]
    end

    libgfortran_platform = deepcopy(platform.target)
    libgfortran_platform["libgfortran_version"] = string(libgfortran_version(VersionNumber(build.src_version)))
    return ExtractSpec[
        ExtractSpec(
            raw"""
            extract ${prefix}/${target}/${lib64}/libgfortran*
            extract ${prefix}/lib/gcc/${target}/${gcc_version}/finclude
            extract ${prefix}/lib/gcc/${target}/${gcc_version}/libcaf_single*
            """,
            [
                FileProduct([raw"${target}/${lib64}/libgfortran.spec"], :libgfortran_spec),
                # Julia runs with its own libgfortran loaded, so don't load a second one into it
                LibraryProduct([raw"${target}/${lib64}/libgfortran"], :libgfortran; dont_dlopen=true),
            ],
            host_spec;
            jll_name = "LibGFortran",
            platform = libgfortran_platform,
            audit_config = target_audit_config,
        ),
        gfortran_spec,
    ]
end
