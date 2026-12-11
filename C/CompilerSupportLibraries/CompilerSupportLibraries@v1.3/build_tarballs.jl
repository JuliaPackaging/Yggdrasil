using BinaryBuilder2
using BinaryBuilder2: default_build_spec_generator, get_default_target_spec
using Pkg.Types: VersionSpec

# CompilerSupportLibraries v1.3 (GCC 14), built with BinaryBuilder2: repackages the GCC 14
# target libraries that `G/GCC/GCC@14` publishes, plus MinGW's
# `libwinpthread` and static/import libraries on Windows, into the layout of the
# BinaryBuilder-built v1.3 releases (`../common.jl`), which Julia 1.12 unpacks
# (`deps/csl.mk`).  Only libgfortran5 platforms are built, as for v1.3.2.

name = "CompilerSupportLibraries"
version = v"1.3.3"

# The GCC version of the libraries; static/import libraries go into `lib/gcc/<triplet>/<major>`
const gcc_major = 14

# A JLL whose files get installed into `${host_prefix}/csl_inputs/<name>`.  The inputs go into
# the build machine's prefix because the auditor resolves libraries against every JLL in the
# target's prefix before our own products, so e.g. our `libgfortran` would depend on
# `GCC_support_libraries_jll`'s `libgcc_s` rather than the one next to it.
csl_input(name, uuid, version, platform) = JLLSource(
    "$(name)_jll",
    platform;
    uuid = Base.UUID(uuid),
    version,
    target = "csl_inputs/$(name)",
)

function csl_sources(platform)
    # The newest registered GCC release of this major version, as the toolchain uses
    gcc_version = VersionSpec(string(gcc_major))
    sources = [
        # `libgcc_s`, `libgomp`, `libatomic`, `libquadmath`, `libssp`, `libitm` and the sanitizers
        csl_input("GCC_support_libraries", "465c4c53-7f13-5720-b733-07d6cbd50c3b", gcc_version, platform),
        csl_input("LibStdCxx", "476790bb-718c-51bf-8f54-ac0345b4adaf", gcc_version, platform),
        # Selected by the platform's `libgfortran_version` tag
        csl_input("LibGFortran", "9c9ced82-e2a6-5832-9acc-0c6924626766", gcc_version, platform),
    ]
    if Sys.iswindows(platform)
        # `libgcc.a`, `crtbegin.o` and `crtend.o`
        push!(sources, csl_input("GCC_crt_objects", "7bc14925-bf4e-535d-80f2-90698dc22d13", gcc_version, platform))
        # `libwinpthread-1.dll` and the MinGW CRT objects and import libraries, at the version
        # GCC is built against (`G/GCC/common.jl`)
        push!(sources, csl_input("Mingw", "2d94bacf-4d71-535d-a47c-45e808015115", v"11.0.1", platform))
    end
    return sources
end

# Static and import libraries that Julia links pkgimages and Windows executables against,
# as in `../common.jl`
const windows_staticlibs = [
    "libadvapi32.a", "libdbghelp.a", "libgcc.a", "libgcc_s.a", "libiphlpapi.a",
    "libkernel32.a", "libmingwex.a", "libmingw32.a", "libmsvcrt.a", "libmsvcrt-os.a",
    "libmoldname.a", "libntdll.a", "libole32.a", "libpsapi.a", "libsecur32.a",
    "libshell32.a", "libssp.a", "libsynchronization.a", "libuser32.a", "libuserenv.a",
    "libuuid.a", "libwinmm.a", "libws2_32.a", "libatomic.dll.a", "libpthread.dll.a",
    "libssp.dll.a", "dllcrt2.o", "crt2.o", "crt2u.o", "crtbegin.o", "crtend.o",
]

# The triplet without tags or OS version, as BinaryBuilder's `aatriplet()` gives it
csl_aatriplet(platform) = triplet(Platform(arch(platform), os(platform); libc = libc(platform), call_abi = call_abi(platform)))
windows_staticlib_dir(platform) = "lib/gcc/$(csl_aatriplet(platform))/$(gcc_major)"

# GCC builds libquadmath only for targets with `__float128`
has_libquadmath(platform) = arch(platform) ∈ ("x86_64", "i686") ||
    (arch(platform) == "powerpc64le" && Sys.islinux(platform)) ||
    (arch(platform) == "aarch64" && Sys.isapple(platform))

script = "GCC_MAJOR=$(gcc_major)\nWINDOWS_STATICLIBS=\"$(join(windows_staticlibs, ' '))\"\n" * raw"""
shopt -s nullglob
inputs="${host_prefix}/csl_inputs"

# The GCC target JLLs keep their libraries in `<gcc triplet>/lib` or `<gcc triplet>/lib64`
gcc_libdirs=()
for jll in GCC_support_libraries LibStdCxx LibGFortran; do
    dirs=( "${inputs}/${jll}"/*/lib* )
    if [[ ${#dirs[@]} == 0 ]]; then
        echo "No libraries found in ${inputs}/${jll}" >&2
        exit 1
    fi
    gcc_libdirs+=( "${dirs[@]}" )
done

if [[ "${target}" == *mingw* ]]; then
    mkdir -p "${bindir}"
    for d in "${gcc_libdirs[@]}"; do
        for f in "${d}"/*.dll; do
            cp -av "${f}" "${bindir}/"
        done
    done
    cp -av "${inputs}"/Mingw/bin/libwinpthread-1.dll "${bindir}/"

    # On Windows, `${target}` is the plain triplet
    destdir="${prefix}/lib/gcc/${target}/${GCC_MAJOR}"
    mkdir -p "${destdir}"
    for lib in ${WINDOWS_STATICLIBS}; do
        # GCC's own `crtbegin.o` and `crtend.o` take precedence over MinGW's
        found=""
        for d in "${inputs}"/GCC_crt_objects/lib/gcc/*/* "${gcc_libdirs[@]}" "${inputs}"/Mingw/lib; do
            if [[ -f "${d}/${lib}" ]]; then
                found="${d}/${lib}"
                break
            fi
        done
        if [[ -z "${found}" ]]; then
            echo "Cannot find ${lib}" >&2
            exit 1
        fi
        install -Dvm 0644 "${found}" "${destdir}/${lib}"
    done
else
    # Copy every shared library, keeping symlinks as symlinks
    mkdir -p "${libdir}"
    for d in "${gcc_libdirs[@]}"; do
        for f in "${d}"/*.${dlext} "${d}"/*.${dlext}.*; do
            case "${f}" in
                *.py) continue ;;
            esac
            cp -av "${f}" "${libdir}/"
        done
    done

    # Drop `.so` linker scripts, except `libgcc_s.so`, through which `gcc -shared`
    # links `libgcc.a` as well (JuliaLang/julia#61824)
    for f in "${libdir}"/*.so; do
        [[ "$(basename "${f}")" == libgcc_s.so ]] && continue
        if [[ "$(head -c 4 "${f}" | tail -c 3)" != ELF ]]; then
            rm -v "${f}"
        fi
    done
fi

# GCC's runtime libraries are GPLv3 with the GCC Runtime Library Exception
install_license "${inputs}"/GCC_support_libraries/share/licenses/GCC/COPYING3 \
                "${inputs}"/GCC_support_libraries/share/licenses/GCC/COPYING.RUNTIME
"""

function csl_products(platform)
    if Sys.isapple(platform)
        # Only `libgcc_s.1.1.dylib` is libgcc_s; x86_64 also has the `libgcc_s.1.dylib` shim
        libgcc_s = LibraryProduct(["lib/libgcc_s.1.1.dylib"], :libgcc_s)
    else
        # `libgcc_s.so` is a linker script, not the library
        libgcc_s = LibraryProduct(["libgcc_s.so.1", "libgcc_s", "libgcc_s_seh", "libgcc_s_sjlj"], :libgcc_s)
    end
    products = AbstractProduct[
        libgcc_s,
        LibraryProduct("libstdc++", :libstdcxx),
        LibraryProduct("libgfortran", :libgfortran),
        LibraryProduct("libgomp", :libgomp),
        LibraryProduct("libatomic", :libatomic),
    ]
    if has_libquadmath(platform)
        push!(products, LibraryProduct("libquadmath", :libquadmath))
    end
    if libc(platform) != "musl"
        push!(products, LibraryProduct("libssp", :libssp))
    end
    if Sys.iswindows(platform)
        push!(products, LibraryProduct("libwinpthread", :libwinpthread))
        dir = windows_staticlib_dir(platform)
        for lib in windows_staticlibs
            push!(products, FileProduct(["$(dir)/$(lib)"], Symbol(replace(lib, r"[.-]" => "_"))))
        end
    end
    return products
end

# Nothing is compiled; the host tools provide `install`
csl_build_spec_generator(host, platform) = default_build_spec_generator(;
    target_toolchains = [],
    host_toolchains = [HostToolsToolchain()],
    host_dependencies = csl_sources(platform),
)(host, platform)

csl_extract_spec_generator(build::BuildConfig, platform::AbstractPlatform) = [
    ExtractSpec(
        raw"""
        extract ${prefix}/*
        """,
        csl_products(platform),
        get_default_target_spec(build);
        jll_name = name,
        platform,
        # GCC links the macOS SDK's `/usr/lib/libiconv.2.dylib` into libstdc++ and the
        # sanitizer runtimes
        audit_config = Sys.isapple(platform) ? AuditConfig(; extra_system_libraries = ["libiconv.2.dylib"]) : nothing,
    ),
]

platforms = map(supported_platforms()) do p
    p = deepcopy(p)
    # Spelled as `LibGFortran_jll`'s artifacts (and `parse(Platform, ...)`) spell it, since
    # tags are matched as strings: a tag of "5" would not select them
    p["libgfortran_version"] = "5.0.0"
    return p
end

build_tarballs(;
    src_name = name,
    src_version = version,
    sources = [],
    script,
    platforms,
    build_spec_generator = csl_build_spec_generator,
    extract_spec_generator = csl_extract_spec_generator,
    julia_compat = "1.12",
)
