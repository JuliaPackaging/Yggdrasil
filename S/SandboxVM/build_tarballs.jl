using BinaryBuilder

name = "SandboxVM"
version = v"2026.12.14"
guest_version = v"2026.12.1"

# Sandbox.jl's macOS helper, which runs the Linux launcher in a libkrun VM, from `deps/`;
# and what it runs in the VM, from UserNSSandbox_jll for aarch64 Linux, which must speak
# the same `deps/vm_protocol.h`
sources = [
    GitSource("https://github.com/JuliaContainerization/Sandbox.jl.git",
              "13eb8f8e942223afcc844d7a2f02b08aa2fc3495"),
    ArchiveSource("https://github.com/JuliaBinaryWrappers/UserNSSandbox_jll.jl/releases/download/UserNSSandbox-v$(guest_version)/UserNSSandbox.v$(guest_version).aarch64-linux-musl.tar.gz",
                  "7abe932930061fb6a8339fd8ca560468dc268f145f6682dc8f3e309d6b14670c";
                  unpack_target="guest"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/Sandbox.jl/deps
# libkrun_jll needs macOS 14
export MACOSX_DEPLOYMENT_TARGET=14.0
mkdir -p ${bindir}
make bindir=${bindir} libkrun=${prefix} ${bindir}/sandbox_vm
# Creating a VM takes the hypervisor entitlement, which BinaryBuilder's audit would drop
# when it signs the helper again with ldid, and which macOS doesn't honour in an ldid
# signature: sign it here, and skip the audit.
${host_bindir}/rcodesign sign --entitlements-xml-file sandbox_vm.entitlements ${bindir}/sandbox_vm
for f in sandbox sandbox_init mke2fs; do
    install -Dvm 755 ${WORKSPACE}/srcdir/guest/bin/${f} ${prefix}/share/sandbox_vm/guest/${f}
done
install_license ${WORKSPACE}/srcdir/Sandbox.jl/LICENSE.md ${WORKSPACE}/srcdir/guest/share/licenses/UserNSSandbox/*
"""

# Hypervisor.framework on Apple silicon
platforms = [Platform("aarch64", "macos")]

products = [
    ExecutableProduct("sandbox_vm", :sandbox_vm),
    FileProduct("share/sandbox_vm/guest", :guest),
]

dependencies = [
    Dependency("libkrun_jll"; compat="1.19.8"),
    HostBuildDependency("rcodesign_jll"),
]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", skip_audit=true)
