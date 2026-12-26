
if SYSTEM_DRIVER_ONLY
    # The user disallows the compat driver: keep it out of LIBPATH, so that
    # dependents and child processes don't load it either.
    compat_libdir = dirname(libcuda_compat)
    filter!(!=(compat_libdir), LIBPATH_list)
    LIBPATH[] = join(filter(!=(compat_libdir), split(LIBPATH[], JLLWrappers.pathsep)), JLLWrappers.pathsep)
    @debug "User disallows using forward-compatible driver."
    return
end

# manual use of preferences, as we can't depend on additional packages in JLLs.
CUDA_Driver_jll_uuid = Base.UUID("4ee394cb-3365-5eb0-8335-949819d2adfc")
preferences = Base.get_preferences(CUDA_Driver_jll_uuid)
function parse_preference(val)
    if isa(val, Bool)
        val
    elseif isa(val, String)
        parsed = tryparse(Bool, val)
        if parsed === nothing
            @error "CUDA compat preference is not valid; expected a boolean, but got '$val'"
            missing
        else
            parsed
        end
    else
        @error "CUDA compat preference is not valid; expected a boolean, but got '$val'"
        missing
    end
end
compat_preference = if haskey(preferences, "compat")
    parse_preference(preferences["compat"])
elseif haskey(ENV, "JULIA_CUDA_USE_COMPAT")
    parse_preference(ENV["JULIA_CUDA_USE_COMPAT"])
else
    missing
end
compat_forced = compat_preference === true

# if anything goes wrong, we keep using the system driver: `libcuda` already holds its
# name (set unconditionally in the module's toplevel block), and only gets replaced at
# the very end when we decide to load the forwards-compatible driver instead.
libcuda_system = Sys.iswindows() ? "nvcuda" : "libcuda.so.1"

# check if we even have an artifact
if @isdefined(libcuda_compat)
    @debug "Forward-compatible driver found at $libcuda_compat"
else
    @debug "No forward-compatible driver available for your platform."
    return
end

# dependents and our own executables inherit LIBPATH, and child processes would load the
# compat driver from it by SONAME. so only expose it once we've decided to use it.
compat_libdir = dirname(libcuda_compat)
filter!(!=(compat_libdir), LIBPATH_list)
LIBPATH[] = join(filter(!=(compat_libdir), split(LIBPATH[], JLLWrappers.pathsep)), JLLWrappers.pathsep)

# check the user preference
if compat_preference !== missing
    if !compat_preference
        @debug "User disallows using forward-compatible driver."
        return
    end
end

# check if the system driver is already loaded. in that case, we have to use it because
# the code that loaded it in the first place might have made assumptions based on it.
if Libdl.dlopen(libcuda_system, Libdl.RTLD_NOLOAD; throw_error=false) !== nothing
    @debug "System CUDA driver already loaded, continuing using it."
    return
end

# collect the compat driver's dependent libraries. not every artifact declares
# every product (the L4T compat drivers lack the newer desktop-only libraries), so
# only reference those that exist. this is a global because dependents inspecting
# the driver we loaded need to preload the same list.
global libcuda_deps = String[]
for dep in [:libcuda_debugger, :libnvidia_nvvm, :libnvidia_ptxjitcompiler,
            :libnvidia_gpucomp, :libnvidia_tileiras]
    isdefined(@__MODULE__, dep) || continue
    push!(libcuda_deps, getfield(@__MODULE__, dep))
end

# fetch driver details
compat_driver_task = @static if VERSION >= v"1.12-"
    # XXX: avoid concurrent compilation (JuliaLang/julia#59834)
    Threads.@spawn :samepool inspect_driver(libcuda_compat, libcuda_deps)
else
    Threads.@spawn inspect_driver(libcuda_compat, libcuda_deps)
end
system_driver_task = @static if VERSION >= v"1.12-"
    # XXX: avoid concurrent compilation (JuliaLang/julia#59834)
    Threads.@spawn :samepool inspect_driver(libcuda_system; inspect_devices=true)
else
    Threads.@spawn inspect_driver(libcuda_system; inspect_devices=true)
end
compat_driver_info = fetch(compat_driver_task)
if compat_driver_info === nothing
    @debug "Forwards-compatible driver is not usable (see above for details); using system driver."
    return
end
@debug "Forwards compatible driver version: $(compat_driver_info.version)"
system_driver_info = fetch(system_driver_task)
if system_driver_info === nothing
    @debug "Could not query the system driver (see above for details); using system driver."
    return
end
@debug "System driver version: $(system_driver_info.version)"

if !compat_forced
    # The forwards-compatible driver is only useful when it is newer than
    # the system driver.
    if compat_driver_info.version <= system_driver_info.version
        @debug "Forwards-compatible driver is not newer than the system driver; using system driver."
        return
    end

    # Newer driver branches can drop support for older hardware and then
    # fail uncleanly at context creation. This was confirmed by NVIDIA for
    # cuda-compat-13.2 on R580 kernels.
    compat_min_cap = if compat_driver_info.version >= v"13.1"
        v"7.5"      # r590 dropped Maxwell, Pascal and Volta
    elseif compat_driver_info.version >= v"12.0"
        v"5.0"      # r525 dropped Kepler
    else
        v"3.5"
    end
    unsupported = VersionNumber[]
    for cap in system_driver_info.capabilities
        if cap < compat_min_cap
            push!(unsupported, cap)
        end
    end
    if !isempty(unsupported)
        @debug "Forwards-compatible driver does not support devices with compute capability $(join(unsupported, ", ")); using system driver."
        return
    end
end

# finally, load the forwards-compatible driver
@debug "Using forwards-compatible CUDA driver."
# CUDA_Runtime_jll's toolkit selection depends on the system driver, which it can't locate
# once the compat driver is loaded. register it here, so that the caches of the packages
# being precompiled go stale when it changes. a pinned toolkit doesn't depend on the driver.
let runtime_prefs = Base.get_preferences(Base.UUID("76a88914-d11a-5bdc-97e0-2f5a05c973a2"))
    if !haskey(runtime_prefs, "version") && get(runtime_prefs, "local", false) ∉ (true, "true")
        Base.include_dependency(system_driver_info.path)
    end
end
global libcuda = libcuda_compat
pushfirst!(LIBPATH_list, compat_libdir)
LIBPATH[] = string(compat_libdir, JLLWrappers.pathsep, LIBPATH[])

# load the driver and its dependencies; this should now always succeed
# as we've already verified that we can load it in a separate process.
for dep in libcuda_deps
    Libdl.dlopen(dep; throw_error=true)
end
Libdl.dlopen(libcuda_compat; throw_error=true)
