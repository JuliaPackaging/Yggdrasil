using BinaryBuilder, Pkg

name = "jax_mps"

version = v"0.11.1"
wheel_url = "https://files.pythonhosted.org/packages/fc/a1/d5d1d08ec568ab6addc3d79b724637137ccee966abd2fa56e840426e6467/jax_mps-0.11.1-py3-none-macosx_14_0_arm64.whl"
wheel_sha256 = "defef43da225b50689e72300f33772610003189377cc09b0acb0f9a1364d4e2a"
# Note: The wheel carries only jax-mps' own license. 

# These are the dependencies compiled into the jax-mps wheel, at the commits it pins:
# project, repository, commit, license path and SHA256.
licenses = [
    ("LLVM", "llvm/llvm-project", "75a45c373407c13a44c7abb28a78d891a97fe665",
     "llvm/LICENSE.TXT", "8d85c1057d742e597985c7d4e6320b015a9139385cff4cbae06ffc0ebe89afee"),
    ("LLVM-regex", "llvm/llvm-project", "75a45c373407c13a44c7abb28a78d891a97fe665",
     "llvm/lib/Support/COPYRIGHT.regex", "0424e57d4303164dc59a8509c20dae0518b853692e5c2b0e98b11816fdbc97c7"),
    ("StableHLO", "openxla/stablehlo", "7b1b15781ccbd770f50c7eef4b0c3e03834649fd",
     "LICENSE", "c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4"),
    ("XLA", "openxla/xla", "dcf304bc5dca1932b99f740b911dbd73631a1a69",
     "LICENSE", "43070e2d4e532684de521b885f385d0841030efa2b1a20bafb76133a5e1379c1"),
    ("MLX", "ml-explore/mlx", "7a1d4f5c12ac82f4b4d0a6e71538d89ca0605247",
     "LICENSE", "ccfab7ccb2ea306f71531c8ca77bb55507606cd90768b1e32b8b52ab5b48cf01"),
    ("MLX-third-party", "ml-explore/mlx", "7a1d4f5c12ac82f4b4d0a6e71538d89ca0605247",
     "ACKNOWLEDGMENTS.md", "754321096cf44f1382ba2bb8309f9b445cffa9ea14ac44b9f21fc34619520b99"),
    ("fmt", "fmtlib/fmt", "407c905e45ad75fc29bf0f9bb7c5c2fd3475976f",
     "LICENSE", "07580f2a3b35709ce703d523f447b242f6dfec7582a8c0df102c7fa2849375f8"),
    ("abseil", "abseil/abseil-cpp", "9ac7062b1860d895fb5a8cbf58c3e9ef8f674b5f",
     "LICENSE", "c79a7fea0e3cac04cd43f20e7b648e5a0ff8fa5344e644b0ee09ca1162b62747"),
    ("protobuf", "protocolbuffers/protobuf", "b407e8416e3893036aee5af9a12bd9b6a0e2b2e6",
     "LICENSE", "6e5e117324afd944dcf67f36cf329843bc1a92229a8cd9bb573d7a83130fea7d"),
    ("utf8_range", "protocolbuffers/protobuf", "b407e8416e3893036aee5af9a12bd9b6a0e2b2e6",
     "third_party/utf8_range/LICENSE", "02de69b64fc36d9e938f418e52723e42f0b2b226d58a9cb3c8dcbdf7059f5074"),
]

# Upstream's prebuilt wheel:
sources = [
    FileSource(wheel_url, wheel_sha256; filename="jax_mps.whl"),
    [FileSource("https://raw.githubusercontent.com/$repo/$commit/$path", sha256; filename="LICENSE-$project")
     for (project, repo, commit, path, sha256) in licenses]...,
]

script = raw"""
cd ${WORKSPACE}/srcdir
unzip -q -d wheel jax_mps.whl
# MLX looks for `mlx.metallib` in the directory of the library it is linked into.
install -Dvm 755 wheel/jax_plugins/mps/lib/libpjrt_plugin_mps.dylib ${libdir}/libpjrt_plugin_mps.dylib
install -Dvm 644 wheel/jax_plugins/mps/lib/mlx.metallib ${libdir}/mlx.metallib
install_license wheel/jax_mps-*.dist-info/licenses/LICENSE LICENSE-*
"""

platforms = supported_platforms()
# Upstream builds the plugin for Apple silicon only.
filter!(p -> Sys.isapple(p) && arch(p) == "aarch64", platforms)

products = [
    # A PJRT plugin is loaded by XLA from its path, so the JLL must not load it itself.
    LibraryProduct("libpjrt_plugin_mps", :libpjrt_plugin_mps; dont_dlopen=true),
    FileProduct("lib/mlx.metallib", :mlx_metallib),
]

dependencies = Dependency[]

build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
    julia_compat="1.10", lazy_artifacts=true
)
