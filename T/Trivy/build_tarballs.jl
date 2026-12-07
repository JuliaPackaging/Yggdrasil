using BinaryBuilder, Pkg

name = "Trivy"
version = v"0.77.0"

sources = [
    GitSource("https://github.com/aquasecurity/trivy.git",
              "4443afacf0ed5869ea54462418ba06d9aaecdc0d";
              tag="v$(version)"),
]

script = "VERSION=$(version)\n" * raw"""
cd ${WORKSPACE}/srcdir/trivy
# Go's work directory fills the sandbox's /tmp: "write /tmp/go-build*: no space left on device"
export GOTMPDIR=${WORKSPACE}/tmpdir
mkdir -pv ${GOTMPDIR}
# `go build` downloads the Go modules that go.mod pins and go.sum checksums.
# Upstream's release build sets the version reported by `trivy --version` this way; it is "dev" otherwise
go build -ldflags "-X github.com/aquasecurity/trivy/pkg/version/app.ver=${VERSION}" -o ${bindir}/trivy${exeext} ./cmd/trivy
install_license LICENSE
"""

platforms = supported_platforms()

products = [
    ExecutableProduct("trivy", :trivy),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               julia_compat="1.6", compilers=[:c, :go])
