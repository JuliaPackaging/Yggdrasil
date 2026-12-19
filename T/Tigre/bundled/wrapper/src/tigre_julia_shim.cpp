#include "tigre_julia_shim.h"

#include <algorithm>
#include <cstring>
#include <limits>
#include <numeric>
#include <vector>
#include <cuda_runtime_api.h>

#include "GpuIds.hpp"
#include "GD_AwTV.hpp"
#include "GD_TV.hpp"
#include "PICCS.hpp"
#include "Siddon_projection.hpp"
#include "Siddon_projection_parallel.hpp"
#include "gpuUtils.hpp"
#include "ray_interpolated_projection.hpp"
#include "ray_interpolated_projection_parallel.hpp"
#include "tigre_julia_runtime.hpp"
#include "types_TIGRE.hpp"
#include "tv_proximal.hpp"
#include "voxel_backprojection.hpp"
#include "voxel_backprojection2.hpp"
#include "voxel_backprojection_parallel.hpp"

namespace {

Geometry convert_geometry(const TigreJuliaGeometry& src) {
    Geometry dst{};
    dst.nVoxelX = src.nVoxelX;
    dst.nVoxelY = src.nVoxelY;
    dst.nVoxelZ = src.nVoxelZ;
    dst.sVoxelX = src.sVoxelX;
    dst.sVoxelY = src.sVoxelY;
    dst.sVoxelZ = src.sVoxelZ;
    dst.dVoxelX = src.dVoxelX;
    dst.dVoxelY = src.dVoxelY;
    dst.dVoxelZ = src.dVoxelZ;
    dst.nDetecU = src.nDetecU;
    dst.nDetecV = src.nDetecV;
    dst.sDetecU = src.sDetecU;
    dst.sDetecV = src.sDetecV;
    dst.dDetecU = src.dDetecU;
    dst.dDetecV = src.dDetecV;
    dst.offOrigX = const_cast<float*>(src.offOrigX);
    dst.offOrigY = const_cast<float*>(src.offOrigY);
    dst.offOrigZ = const_cast<float*>(src.offOrigZ);
    dst.DSO = const_cast<float*>(src.DSO);
    dst.offDetecU = const_cast<float*>(src.offDetecU);
    dst.offDetecV = const_cast<float*>(src.offDetecV);
    dst.DSD = const_cast<float*>(src.DSD);
    dst.dRoll = const_cast<float*>(src.dRoll);
    dst.dPitch = const_cast<float*>(src.dPitch);
    dst.dYaw = const_cast<float*>(src.dYaw);
    dst.COR = const_cast<float*>(src.COR);
    dst.unitX = 1.0f;
    dst.unitY = 1.0f;
    dst.unitZ = 1.0f;
    dst.alpha = 0.0f;
    dst.theta = 0.0f;
    dst.psi = 0.0f;
    dst.maxLength = 0.0f;
    dst.accuracy = src.accuracy;
    return dst;
}

bool geometry_has_nulls(const TigreJuliaGeometry& geo) {
    return geo.offOrigX == nullptr || geo.offOrigY == nullptr || geo.offOrigZ == nullptr ||
           geo.DSO == nullptr || geo.offDetecU == nullptr || geo.offDetecV == nullptr ||
           geo.DSD == nullptr || geo.dRoll == nullptr || geo.dPitch == nullptr ||
           geo.dYaw == nullptr || geo.COR == nullptr;
}

void select_gpu_ids(GpuIds& ids, const int* gpu_ids, int gpu_count) {
    std::vector<int> all_ids;
    if (gpu_count <= 0 || gpu_ids == nullptr) {
        int device_count = 0;
        const cudaError_t status = cudaGetDeviceCount(&device_count);
        if (status != cudaSuccess) {
            throw std::runtime_error(cudaGetErrorString(status));
        }
        if (device_count == 0) {
            throw std::runtime_error("no CUDA devices available");
        }
        if (device_count < 0) {
            throw std::runtime_error("invalid CUDA device count");
        }
        all_ids.resize(static_cast<size_t>(device_count));
        std::iota(all_ids.begin(), all_ids.end(), 0);
        gpu_ids = all_ids.data();
        gpu_count = device_count;
    }

    ids.SetIds(gpu_count, const_cast<int*>(gpu_ids));
    if (ids.GetLength() != gpu_count) {
        throw std::runtime_error("could not store CUDA device IDs");
    }
}

template <typename Function>
int wrap_call(const char* tag, Function&& fn) {
    try {
        tigre_julia_clear_last_error();
        fn();
        return TIGRE_JULIA_STATUS_SUCCESS;
    } catch (const TigreJuliaError& err) {
        tigre_julia_set_last_error(err.tag(), err.what());
        return TIGRE_JULIA_STATUS_RUNTIME_ERROR;
    } catch (const std::exception& err) {
        tigre_julia_set_last_error(tag, err.what());
        return TIGRE_JULIA_STATUS_RUNTIME_ERROR;
    } catch (...) {
        tigre_julia_set_last_error(tag, "unknown C++ exception");
        return TIGRE_JULIA_STATUS_RUNTIME_ERROR;
    }
}

bool valid_volume_dims(int nVoxelX, int nVoxelY, int nVoxelZ) {
    return nVoxelX > 0 && nVoxelY > 0 && nVoxelZ > 0;
}

const char* projection_size_error(const TigreJuliaGeometry& geo, int nangles, size_t& pixels) {
    if (!valid_volume_dims(geo.nVoxelX, geo.nVoxelY, geo.nVoxelZ)) {
        return "voxel dimensions must be positive";
    }
    if (geo.nDetecU <= 0 || geo.nDetecV <= 0) {
        return "detector dimensions must be positive";
    }

    // Cap the byte extent at the smaller of the size and pointer difference limits.
    constexpr size_t max_elements =
        std::min(std::numeric_limits<size_t>::max(),
                 static_cast<size_t>(std::numeric_limits<ptrdiff_t>::max())) / sizeof(float);
    const size_t width = static_cast<size_t>(geo.nDetecU);
    const size_t height = static_cast<size_t>(geo.nDetecV);
    if (width > max_elements / height) {
        return "projection size exceeds addressable range";
    }

    pixels = width * height;
    if (pixels > max_elements / static_cast<size_t>(nangles)) {
        return "projection size exceeds addressable range";
    }
    return nullptr;
}

void fill_image_size(long (&image_size)[3], int nVoxelX, int nVoxelY, int nVoxelZ) {
    image_size[0] = static_cast<long>(nVoxelX);
    image_size[1] = static_cast<long>(nVoxelY);
    image_size[2] = static_cast<long>(nVoxelZ);
}

}  // namespace

extern "C" int tigre_julia_ax(
    const float* volume,
    const TigreJuliaGeometry* geometry,
    const float* angles,
    int nangles,
    int projection_type,
    const int* gpu_ids,
    int gpu_count,
    float* projections_out) {
    if (volume == nullptr || geometry == nullptr || angles == nullptr || projections_out == nullptr ||
        nangles <= 0 || geometry_has_nulls(*geometry)) {
        tigre_julia_set_last_error("tigre_julia_ax", "null pointer or invalid argument");
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    size_t pixels_per_projection = 0;
    if (const char* error = projection_size_error(*geometry, nangles, pixels_per_projection)) {
        tigre_julia_set_last_error("tigre_julia_ax", error);
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    return wrap_call("tigre_julia_ax", [&]() {
        Geometry native_geo = convert_geometry(*geometry);
        GpuIds ids;
        select_gpu_ids(ids, gpu_ids, gpu_count);
        std::vector<float*> result_ptrs(static_cast<size_t>(nangles));
        for (int i = 0; i < nangles; ++i) {
            result_ptrs[static_cast<size_t>(i)] =
                projections_out + static_cast<size_t>(i) * pixels_per_projection;
        }

        if (geometry->mode == TIGRE_JULIA_MODE_PARALLEL) {
            if (projection_type == TIGRE_JULIA_PROJECTION_INTERPOLATED) {
                interpolation_projection_parallel(
                    const_cast<float*>(volume), native_geo, result_ptrs.data(), angles, nangles, ids);
            } else {
                siddon_ray_projection_parallel(
                    const_cast<float*>(volume), native_geo, result_ptrs.data(), angles, nangles, ids);
            }
        } else {
            if (projection_type == TIGRE_JULIA_PROJECTION_INTERPOLATED) {
                interpolation_projection(
                    const_cast<float*>(volume), native_geo, result_ptrs.data(), angles, nangles, ids);
            } else {
                siddon_ray_projection(
                    const_cast<float*>(volume), native_geo, result_ptrs.data(), angles, nangles, ids);
            }
        }
    });
}

extern "C" int tigre_julia_atb(
    const float* projections,
    const TigreJuliaGeometry* geometry,
    const float* angles,
    int nangles,
    int backprojection_type,
    const int* gpu_ids,
    int gpu_count,
    float* volume_out) {
    if (projections == nullptr || geometry == nullptr || angles == nullptr || volume_out == nullptr ||
        nangles <= 0 || geometry_has_nulls(*geometry)) {
        tigre_julia_set_last_error("tigre_julia_atb", "null pointer or invalid argument");
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    size_t pixels_per_projection = 0;
    if (const char* error = projection_size_error(*geometry, nangles, pixels_per_projection)) {
        tigre_julia_set_last_error("tigre_julia_atb", error);
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    return wrap_call("tigre_julia_atb", [&]() {
        Geometry native_geo = convert_geometry(*geometry);
        GpuIds ids;
        select_gpu_ids(ids, gpu_ids, gpu_count);

        if (geometry->mode == TIGRE_JULIA_MODE_PARALLEL) {
            voxel_backprojection_parallel(
                const_cast<float*>(projections), native_geo, volume_out, angles, nangles, ids);
        } else if (backprojection_type == TIGRE_JULIA_BACKPROJECTION_MATCHED) {
            voxel_backprojection2(
                const_cast<float*>(projections), native_geo, volume_out, angles, nangles, ids);
        } else {
            voxel_backprojection(
                const_cast<float*>(projections), native_geo, volume_out, angles, nangles, ids);
        }
    });
}

extern "C" int tigre_julia_get_gpu_count(void) {
    return GetGpuCount();
}

extern "C" int tigre_julia_min_tv(
    const float* volume,
    int nVoxelX,
    int nVoxelY,
    int nVoxelZ,
    float alpha,
    int maxiter,
    const int* gpu_ids,
    int gpu_count,
    float* volume_out) {
    if (volume == nullptr || volume_out == nullptr || !valid_volume_dims(nVoxelX, nVoxelY, nVoxelZ) || maxiter < 0) {
        tigre_julia_set_last_error("tigre_julia_min_tv", "null pointer or invalid argument");
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    return wrap_call("tigre_julia_min_tv", [&]() {
        long image_size[3];
        fill_image_size(image_size, nVoxelX, nVoxelY, nVoxelZ);
        GpuIds ids;
        select_gpu_ids(ids, gpu_ids, gpu_count);
        pocs_tv(const_cast<float*>(volume), volume_out, alpha, image_size, maxiter, ids);
    });
}

extern "C" int tigre_julia_awmin_tv(
    const float* volume,
    int nVoxelX,
    int nVoxelY,
    int nVoxelZ,
    float alpha,
    int maxiter,
    float delta,
    const int* gpu_ids,
    int gpu_count,
    float* volume_out) {
    if (volume == nullptr || volume_out == nullptr || !valid_volume_dims(nVoxelX, nVoxelY, nVoxelZ) || maxiter < 0) {
        tigre_julia_set_last_error("tigre_julia_awmin_tv", "null pointer or invalid argument");
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    return wrap_call("tigre_julia_awmin_tv", [&]() {
        long image_size[3];
        fill_image_size(image_size, nVoxelX, nVoxelY, nVoxelZ);
        GpuIds ids;
        select_gpu_ids(ids, gpu_ids, gpu_count);
        aw_pocs_tv(const_cast<float*>(volume), volume_out, alpha, image_size, maxiter, delta, ids);
    });
}

extern "C" int tigre_julia_tvdenoise(
    const float* volume,
    int nVoxelX,
    int nVoxelY,
    int nVoxelZ,
    float lambda,
    const float* spacing_xyz,
    int maxiter,
    const int* gpu_ids,
    int gpu_count,
    float* volume_out) {
    if (volume == nullptr || volume_out == nullptr || spacing_xyz == nullptr ||
        !valid_volume_dims(nVoxelX, nVoxelY, nVoxelZ) || maxiter < 0) {
        tigre_julia_set_last_error("tigre_julia_tvdenoise", "null pointer or invalid argument");
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    return wrap_call("tigre_julia_tvdenoise", [&]() {
        long image_size[3];
        fill_image_size(image_size, nVoxelX, nVoxelY, nVoxelZ);
        GpuIds ids;
        select_gpu_ids(ids, gpu_ids, gpu_count);
        tvdenoising(const_cast<float*>(volume), volume_out, lambda, spacing_xyz, image_size, maxiter, ids);
    });
}

extern "C" int tigre_julia_piccs_tv(
    const float* volume,
    const float* prior,
    int nVoxelX,
    int nVoxelY,
    int nVoxelZ,
    float alpha,
    float ratio,
    int maxiter,
    const int* gpu_ids,
    int gpu_count,
    float* volume_out) {
    if (volume == nullptr || prior == nullptr || volume_out == nullptr ||
        !valid_volume_dims(nVoxelX, nVoxelY, nVoxelZ) || maxiter < 0) {
        tigre_julia_set_last_error("tigre_julia_piccs_tv", "null pointer or invalid argument");
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    return wrap_call("tigre_julia_piccs_tv", [&]() {
        long image_size[3];
        fill_image_size(image_size, nVoxelX, nVoxelY, nVoxelZ);
        GpuIds ids;
        select_gpu_ids(ids, gpu_ids, gpu_count);
        piccs_tv(volume, prior, volume_out, alpha, ratio, image_size, maxiter, ids);
    });
}

extern "C" int tigre_julia_get_gpu_name(int device_id, char* name, size_t name_len) {
    constexpr const char* tag = "tigre_julia_get_gpu_name";
    if (name != nullptr && name_len > 0) {
        name[0] = '\0';
    }
    if (name == nullptr || name_len == 0 || device_id < 0) {
        tigre_julia_set_last_error(tag, device_id < 0 ? "negative GPU ID" : "invalid output buffer");
        return TIGRE_JULIA_STATUS_INVALID_ARGUMENT;
    }

    cudaDeviceProp properties{};
    const cudaError_t status = cudaGetDeviceProperties(&properties, device_id);
    if (status != cudaSuccess) {
        tigre_julia_set_last_error(tag, cudaGetErrorString(status));
        return status == cudaErrorInvalidDevice ? TIGRE_JULIA_STATUS_INVALID_ARGUMENT
                                                : TIGRE_JULIA_STATUS_RUNTIME_ERROR;
    }

    const char* end = static_cast<const char*>(
        std::memchr(properties.name, '\0', sizeof(properties.name)));
    const size_t available = end == nullptr ? sizeof(properties.name)
                                            : static_cast<size_t>(end - properties.name);
    const size_t copied = std::min(available, name_len - 1);
    std::memcpy(name, properties.name, copied);
    name[copied] = '\0';
    tigre_julia_clear_last_error();
    return TIGRE_JULIA_STATUS_SUCCESS;
}

extern "C" const char* tigre_julia_error_string(int status) {
    switch (status) {
        case TIGRE_JULIA_STATUS_SUCCESS:
            return "success";
        case TIGRE_JULIA_STATUS_INVALID_ARGUMENT:
            return "invalid argument";
        case TIGRE_JULIA_STATUS_RUNTIME_ERROR:
            return "native runtime error";
        default:
            return "unknown status";
    }
}
