# Sources required for all builds
sources = [
    ArchiveSource("https://gitlab.com/libxc/libxc/-/archive/$(version)/libxc-$(version).tar.bz2",
                  "7d9fc75332ffa9684f1fcfcaf2315086d20300fc9de49a86dcc4766dea158d1c"),
]

# Disable unsupported platforms
function remove_unsupported_platforms(platforms)
    filter(platforms) do p
        # Internal compiler error on aarch64 with the older GCC toolchains
        Sys.islinux(p) && arch(p) == "aarch64" && libgfortran_version(p) <= v"4" && return false

        true
    end
end
