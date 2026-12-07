using BinaryBuilder

name = "jacquard"
# Begin Jacquard release sources
version = v"0.1.0"

sources = [
    GitSource("https://github.com/open-and-sustainable/jacquard", "b2ecd278dd79c862b2e39badd565c87efd573d26"; tag="v0.1.0"),
    ArchiveSource("https://proxy.golang.org/github.com/santhosh-tekuri/jsonschema/v6/@v/v6.0.2.zip", "fe5eb88614e560d2072d1f95708ac217b6cb047789531ad633114ec277338635"),
    ArchiveSource("https://proxy.golang.org/golang.org/x/text/@v/v0.14.0.zip", "b9814897e0e09cd576a7a013f066c7db537a3d538d2e0f60f0caee9bc1b3f4af"),
]

prepare_sources = raw"""
release_tag=v0.1.0
go mod edit -replace "github.com/santhosh-tekuri/jsonschema/v6=${WORKSPACE}/srcdir/github.com/santhosh-tekuri/jsonschema/v6@v6.0.2"
install -m 644 "${WORKSPACE}/srcdir/github.com/santhosh-tekuri/jsonschema/v6@v6.0.2/LICENSE" "${prefix}/share/licenses/jacquard/github.com-santhosh-tekuri-jsonschema-v6.txt"
go mod edit -replace "golang.org/x/text=${WORKSPACE}/srcdir/golang.org/x/text@v0.14.0"
install -m 644 "${WORKSPACE}/srcdir/golang.org/x/text@v0.14.0/LICENSE" "${prefix}/share/licenses/jacquard/golang.org-x-text.txt"
"""
# End Jacquard release sources

script = raw"""
cd "${WORKSPACE}/srcdir/jacquard"
install_license LICENSE
export CGO_ENABLED=1 GOTOOLCHAIN=local GOWORK=off GOPROXY=off GOSUMDB=off
""" * prepare_sources * raw"""
mkdir -p "${libdir}" "${includedir}"
go build -mod=readonly -trimpath -buildvcs=false -buildmode=c-shared \
    -ldflags "-X github.com/open-and-sustainable/jacquard/internal/buildinfo.version=${release_tag}" \
    -o "${libdir}/libjacquard.${dlext}" ./utils/sharedlib
mv "${libdir}/libjacquard.h" "${includedir}/"
"""

platforms = [
    Platform("x86_64", "linux"),
    Platform("aarch64", "linux"),
    Platform("x86_64", "macos"),
    Platform("aarch64", "macos"),
    Platform("x86_64", "windows"),
]
products = [LibraryProduct("libjacquard", :libjacquard)]

build_tarballs(ARGS, name, version, sources, script, platforms, products, Dependency[];
               compilers=[:c, :go], preferred_gcc_version=v"13", julia_compat="1.10")
