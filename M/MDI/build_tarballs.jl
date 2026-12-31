using BinaryBuilder, Pkg
using Base.BinaryPlatforms

const YGGDRASIL_DIR = "../.."
include(joinpath(YGGDRASIL_DIR, "platforms", "mpi.jl"))

name = "MDI"
version = v"1.4.40"

sources = [
    GitSource("https://github.com/MolSSI-MDI/MDI_Library.git",
              "3d0b72b8e191d95291a2daead20e588f21980471"; tag="v$(version)"),
]

script = raw"""
cd ${WORKSPACE}/srcdir/MDI_Library
# Build the C API with native plugins and MPI, without Python or Fortran.
cmake -B build \
    -DCMAKE_INSTALL_PREFIX=${prefix} \
    -DCMAKE_TOOLCHAIN_FILE=${CMAKE_TARGET_TOOLCHAIN} \
    -DCMAKE_BUILD_TYPE=Release \
    -DMPI_HOME=${prefix} \
    -DBUILD_SHARED_LIBS=ON \
    -DMDI_CXX=OFF \
    -DMDI_Fortran=OFF \
    -DMDI_Python=OFF \
    -DMDI_Python_PLUGINS=OFF \
    -DMDI_USE_MPI=ON
cmake --build build --parallel ${nproc}
cmake --install build
install_license LICENSE
"""

augment_platform_block = """
    using Base.BinaryPlatforms
    $(MPI.augment)
    augment_platform!(platform::Platform) = augment_mpi!(platform)
    """

platforms = supported_platforms()
platforms, dependencies = MPI.augment_platforms(platforms)
append!(dependencies, [
    # OpenMPI links libatomic; 1.1.2 is the oldest version shipped by Julia 1.10.
    Dependency(PackageSpec(name="CompilerSupportLibraries_jll", uuid="e66e0078-7015-5450-92f7-15fbd957f2ae"); compat="1.1.2"),
    # MPICH and MPIABI require Hwloc, which requires XML2. Newer XML2_jll builds reference musl 1.2
    # time64 symbols missing from the 32-bit musl sysroot. Build against the previous XML2 instead;
    # this works at run time on musl >= 1.2 and fails with an error message otherwise.
    BuildDependency(PackageSpec(; name="XML2_jll", version=v"2.15.4+0");
                    platforms=filter(p -> Sys.islinux(p) && libc(p) == "musl" && nbits(p) == 32, platforms)),
])

products = [
    LibraryProduct("libmdi", :libmdi),
]

# Keep MPItrampoline from loading `mpiwrapper.so` when the audit dlopens the products.
ENV["MPITRAMPOLINE_DELAY_INIT"] = "1"

# The MPI JLLs ship only libgfortran5 builds, which GCC 8 or newer selects.
build_tarballs(ARGS, name, version, sources, script, platforms, products, dependencies;
               augment_platform_block, julia_compat="1.10", preferred_gcc_version=v"8")
