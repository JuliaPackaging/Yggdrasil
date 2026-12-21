sources = [
    GitSource("https://github.com/ml-explore/mlx-c.git", "a26f2d584a14ec619ae8db9a09be03becd47598a"; tag="v$(version)"),
    DirectorySource(joinpath(@__DIR__, "bundled")),
]

script = raw"""
cd $WORKSPACE/srcdir/mlx-c

for patch in ${WORKSPACE}/srcdir/patches/*.patch; do
    atomic_patch -p1 $patch
done

CMAKE_EXTRA_OPTIONS=()
if [[ $bb_full_target == *cuda* ]]; then
    CMAKE_EXTRA_OPTIONS+=(
        -DCMAKE_RELEASE_POSTFIX=_cuda # A SONAME of its own, so that libmlxc_cuda can be loaded next to libmlxc
        -DCUDAToolkit_ROOT=${prefix}/cuda # MLX_CUDA's CMake package configuration finds CUDAToolkit and CUDNN
        -DCUDNN_INCLUDE_PATH=${includedir}
        -DCUDNN_LIBRARY_PATH=${libdir}
    )
fi

cmake \
    -B build \
    -DBUILD_SHARED_LIBS=ON \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=$prefix \
    -DCMAKE_TOOLCHAIN_FILE=$CMAKE_TARGET_TOOLCHAIN \
    -DMLX_C_BUILD_EXAMPLES=OFF \
    -DMLX_C_USE_SYSTEM_MLX=ON \
    -G Ninja \
    "${CMAKE_EXTRA_OPTIONS[@]}"
cmake --build build --parallel $nproc
cmake --install build
install_license LICENSE
"""

products = Product[
    FileProduct("include/mlx/c/mlx.h", :mlx_c_mlx_h),
    LibraryProduct(["libmlxc", "mlxc"], :libmlxc),
]
