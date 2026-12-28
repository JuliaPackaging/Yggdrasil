using BinaryBuilder2
using BinaryBuilder2: get_default_target_spec, default_build_spec_generator

# CompilerSupportLibraries built with BinaryBuilder2: the GCC runtime libraries, copied out of
# the JLLs that `G/GCC/GCC@<major>` builds (`GCC_support_libraries_jll`, `LibStdCxx_jll`,
# `LibGFortran_jll`, `GCC_crt_objects_jll`) and, on Windows, `Mingw_jll`.  Those JLLs are
# build-time dependencies only: this JLL ships its own copy of the libraries and depends on
# no other JLL, as Julia's stdlib of the same name must.

# The versions of the JLLs of each GCC major version's runtime libraries
const csl_gcc_jll_versions = Dict(
    # GCC 14.4.0 (`GCC@14`, Yggdrasil #16092)
    14 => Dict(
        "GCC_support_libraries_jll" => v"14.4.3",
        "LibStdCxx_jll" => v"14.4.2",
        "LibGFortran_jll" => v"14.4.1",
        "GCC_crt_objects_jll" => v"14.4.2",
    ),
    # GCC 15.3.0 (`GCC@15`, Yggdrasil #16260)
    15 => Dict(
        "GCC_support_libraries_jll" => v"15.3.1",
        "LibStdCxx_jll" => v"15.3.1",
        "LibGFortran_jll" => v"15.3.1",
        "GCC_crt_objects_jll" => v"15.3.1",
    ),
)

# The triplet naming `lib/gcc/<triplet>/<gcc_major>`, where Julia's `deps/csl.mk` finds the
# static libraries and objects: BinaryBuilder's `aatriplet`, without OS versions.
csl_static_triplet(target::AbstractString) =
    replace(target, r"^armv[67]l-" => "arm-", r"(darwin|freebsd)[0-9.]+$" => s"\1")

const csl_script = raw"""
# The GCC JLLs are installed in `${prefix}/gcc`, `Mingw_jll` in `${prefix}/mingw`: only the
# files copied out of them below end up in this JLL.
shopt -s nullglob
gcc_libdirs=( ${prefix}/gcc/*/lib* )
if [[ ${#gcc_libdirs[@]} == 0 ]]; then
    echo "No GCC runtime library directory in ${prefix}/gcc" >&2
    exit 1
fi
# `GCC_crt_objects_jll` installs into `lib/gcc/<triplet>/<GCC version>`
gcc_versions=( ${prefix}/gcc/lib/gcc/*/* )
if [[ ${#gcc_versions[@]} != 1 ]]; then
    echo "Expected one GCC version in ${prefix}/gcc/lib/gcc, found: ${gcc_versions[*]}" >&2
    exit 1
fi
GCC_MAJOR=$(basename "${gcc_versions[0]}")
GCC_MAJOR=${GCC_MAJOR%%.*}
static_destdir="${prefix}/lib/gcc/$(sed -E -e 's/^armv[67]l-/arm-/' -e 's/(darwin|freebsd)[0-9.]+$/\1/' <<< "${target}")/${GCC_MAJOR}"

# Every shared library and its symlinks, including the linker script `libgcc_s.so`, which
# lets `gcc -shared` linking against this prefix pick up `libgcc.a` (JuliaLang/julia#61824)
mkdir -p ${shlibdir}
for d in "${gcc_libdirs[@]}"; do
    for f in ${d}/*.${dlext} ${d}/*.${dlext}.*; do
        # Skip the GDB pretty printers (`libstdc++.so.6.0.33-gdb.py`) and, on Windows,
        # the import libraries (`libgfortran.dll.a`)
        [[ "${f}" == *.py || "${f}" == *.a ]] && continue
        cp -av "${f}" ${shlibdir}/
    done
done

# Install the one file named `${2}` found under `${1}` into `${static_destdir}`
install_one() {
    local found=( $(find "${1}" -name "${2}") )
    if [[ ${#found[@]} != 1 ]]; then
        echo "Expected exactly one ${2} in ${1}, found: ${found[*]}" >&2
        exit 1
    fi
    install -Dvm 0644 "${found[0]}" "${static_destdir}/${2}"
}

if [[ ${target} == *-mingw* ]]; then
    cp -av ${prefix}/mingw/bin/libwinpthread-1.dll ${shlibdir}/

    # Static and import libraries and CRT objects for linking pkgimages and for direct
    # `ld` links of Windows executables and DLLs (JuliaLang/julia#48081)
    # From GCC (MinGW-w64 also has a `crtbegin.o` and `crtend.o`, which GCC doesn't use)
    for lib in libgcc.a libgcc_s.a libssp.a libatomic.dll.a libssp.dll.a crtbegin.o crtend.o; do
        install_one ${prefix}/gcc "${lib}"
    done
    # From MinGW-w64
    for lib in libadvapi32.a libdbghelp.a libiphlpapi.a libkernel32.a libmingwex.a libmingw32.a libmsvcrt.a \
               libmsvcrt-os.a libmoldname.a libntdll.a libole32.a libpsapi.a libsecur32.a libshell32.a \
               libsynchronization.a libuser32.a libuserenv.a libuuid.a libwinmm.a libws2_32.a libpthread.dll.a \
               dllcrt2.o crt2.o crt2u.o; do
        install_one ${prefix}/mingw "${lib}"
    done
elif [[ "${UNIX_STATICLIBS}" == "true" ]]; then
    # `libgcc.a` and the CRT objects for linking pkgimages (`Base.Linking`).  FreeBSD's base
    # system has its own `libgcc.a` (LLVM's compiler-rt builtins) and CRT objects, which its
    # system compiler links; elsewhere these come from GCC.
    gcc_files=()
    sysroot_files=()
    if [[ ${target} == *-freebsd* ]]; then
        sysroot_files+=( libgcc.a crti.o crtn.o crtbeginS.o crtendS.o )
    elif [[ ${target} == *-linux-* ]]; then
        gcc_files+=( libgcc.a crtbeginS.o crtendS.o )
        sysroot_files+=( crti.o crtn.o )
        if [[ ${target} == *-linux-gnu* ]]; then
            sysroot_files+=( libc_nonshared.a )
        fi
    else
        gcc_files+=( libgcc.a )
    fi
    for lib in "${gcc_files[@]}"; do
        install_one ${prefix}/gcc "${lib}"
    done
    # From the sysroot of the target toolchain
    for lib in "${sysroot_files[@]}"; do
        path=$(${CC} -print-file-name="${lib}")
        if [[ "${path}" != /* ]]; then
            echo "The target toolchain has no ${lib}" >&2
            exit 1
        fi
        install -Dvm 0644 "${path}" "${static_destdir}/${lib}"
    done
fi

if [[ ${target} == *-darwin* ]]; then
    # The `libgcc_s.1.dylib` compatibility shim forwards to `libgcc_s.1.1.dylib`, but its
    # reference to it is the absolute path in GCC's build prefix
    for dep in $(otool -L ${shlibdir}/libgcc_s.1.dylib 2>/dev/null | awk '/libgcc_s\.1\.1\.dylib/ {print $1}'); do
        if [[ "${dep}" != @rpath/* ]]; then
            install_name_tool -change "${dep}" @rpath/libgcc_s.1.1.dylib ${shlibdir}/libgcc_s.1.dylib
        fi
    done
fi

# The licenses of GCC's runtime libraries (GPL 3 with the GCC Runtime Library Exception)
# and, on Windows, of the MinGW-w64 runtime (`libwinpthread` and the import libraries)
gcc_licenses=( $(echo ${prefix}/gcc/share/licenses/*/COPYING*) )
install_license "${gcc_licenses[@]}"
if [[ ${target} == *-mingw* ]]; then
    install_license ${prefix}/mingw/share/licenses/Mingw/COPYING.MinGW-w64*
fi
"""

function csl_products(platform, gcc_major::Int, unix_staticlibs::Bool)
    products = AbstractProduct[
        LibraryProduct([
                # On Linux and FreeBSD, `libgcc_s.so` is a linker script, not the library
                "lib/libgcc_s.so.1",
                "libgcc_s",
                # Windows names of libgcc_s
                "libgcc_s_seh",
                "libgcc_s_sjlj",
            ],
            :libgcc_s,
        ),
        LibraryProduct("libstdc++", :libstdcxx),
        LibraryProduct("libgfortran", :libgfortran),
        LibraryProduct("libgomp", :libgomp),
        LibraryProduct("libatomic", :libatomic),
    ]
    # `libgfortran` links `libquadmath` wherever GCC has `__float128`.  Julia's stdlib
    # wrapper of this JLL also has a `libquadmath` product.
    if arch(platform) ∈ ("x86_64", "i686", "powerpc64le") || Sys.isapple(platform)
        push!(products, LibraryProduct("libquadmath", :libquadmath))
    end
    # GCC builds no libssp for musl
    if libc(platform) != "musl"
        push!(products, LibraryProduct("libssp", :libssp))
    end
    destdir = "lib/gcc/$(csl_static_triplet(triplet(BinaryBuilder2.gcc_platform(platform))))/$(gcc_major)"
    static_files = String[]
    if Sys.iswindows(platform)
        # The other libraries link it
        push!(products, LibraryProduct("libwinpthread", :libwinpthread))
        append!(static_files, ["libadvapi32.a", "libdbghelp.a", "libgcc.a", "libgcc_s.a", "libiphlpapi.a",
                               "libkernel32.a", "libmingwex.a", "libmingw32.a", "libmsvcrt.a", "libmsvcrt-os.a",
                               "libmoldname.a", "libntdll.a", "libole32.a", "libpsapi.a", "libsecur32.a",
                               "libshell32.a", "libssp.a", "libsynchronization.a", "libuser32.a", "libuserenv.a",
                               "libuuid.a", "libwinmm.a", "libws2_32.a", "libatomic.dll.a", "libpthread.dll.a",
                               "libssp.dll.a", "dllcrt2.o", "crt2.o", "crt2u.o", "crtbegin.o", "crtend.o"])
    elseif unix_staticlibs
        push!(static_files, "libgcc.a")
        if Sys.islinux(platform) || Sys.isfreebsd(platform)
            append!(static_files, ["crti.o", "crtn.o", "crtbeginS.o", "crtendS.o"])
            if libc(platform) == "glibc"
                push!(static_files, "libc_nonshared.a")
                push!(products, FileProduct("lib/libgcc_s.so", :libgcc_s_linker_script))
            end
        end
    end
    for file in static_files
        push!(products, FileProduct("$(destdir)/$(file)", Symbol(replace(file, "." => "_", "-" => "_"))))
    end
    return products
end

"""
    build_csl_bb2(version; gcc_major, unix_staticlibs, julia_compat)

Build CompilerSupportLibraries `version` for libgfortran 5 on every supported platform, with
the runtime libraries of GCC `gcc_major(platform)`.  `unix_staticlibs` also ships `libgcc.a`
and the CRT objects (and, on glibc, `libc_nonshared.a`) that Julia links pkgimages with
outside Windows; Windows always gets its static and import libraries.
"""
function build_csl_bb2(version::VersionNumber; gcc_major::Function, unix_staticlibs::Bool,
                       julia_compat::String)
    name = "CompilerSupportLibraries"
    script = "UNIX_STATICLIBS=$(unix_staticlibs)\n" * csl_script

    platforms = map(supported_platforms()) do p
        p = deepcopy(p)
        p["libgfortran_version"] = "5.0.0"
        return p
    end

    function build_spec_generator(host, platform)
        target = BinaryBuilder2.host_if_crossplatform(platform)
        gcc_deps = [JLLSource(jll; version, target="gcc")
                    for (jll, version) in csl_gcc_jll_versions[gcc_major(target)]]
        if Sys.iswindows(target)
            # The MinGW-w64 version that GCC's runtime libraries were built against
            push!(gcc_deps, JLLSource("Mingw_jll"; version=v"11.0.1", target="mingw"))
        end
        return default_build_spec_generator(;
            target_build_time_dependencies = gcc_deps,
        )(host, platform)
    end

    function extract_spec_generator(build_config, platform)
        return ExtractSpec[
            ExtractSpec(
                raw"""
                extract ${prefix}/*
                """,
                csl_products(platform, gcc_major(platform), unix_staticlibs),
                get_default_target_spec(build_config);
                jll_name = name,
                platform,
                # On macOS, libstdc++ links the system's `/usr/lib/libiconv.2.dylib`
                audit_config = Sys.isapple(platform) ? AuditConfig(; extra_system_libraries = ["libiconv.2.dylib"]) : nothing,
            ),
        ]
    end

    build_tarballs(;
        src_name = name,
        src_version = version,
        sources = [],
        script,
        platforms,
        build_spec_generator,
        extract_spec_generator,
        julia_compat,
    )
end
