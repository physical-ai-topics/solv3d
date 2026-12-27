#include "Surface.h"
#include "xatlas.h"
#include <cmath>
#include <memory>
#define STB_IMAGE_IMPLEMENTATION
// The Windows Swift toolchain may see MSVC's SIMD declarations without
// Clang's intrinsic definitions. Use stb's scalar JPEG decoder there.
#ifdef _WIN32
#define STBI_NO_SIMD
#endif
#define STBI_ONLY_HDR
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_NO_STDIO
#define STBI_MAX_DIMENSIONS 8192
#include "stb_image.h"

uint8_t *surface_decode(const uint8_t *bytes, int count, int *width, int *height) {
    int channels;
    if (!stbi_info_from_memory(bytes, count, width, height, &channels)
        || *width < 1 || *height < 1 || *width > 8192 || *height > 8192
        || *width * *height > 16777216) return nullptr;
    if (stbi_is_hdr_from_memory(bytes, count)) return nullptr;
    return stbi_load_from_memory(bytes, count, width, height, &channels, 4);
}

void surface_free(void *ptr) { stbi_image_free(ptr); }

uint32_t surface_atlas(const void *points, uint32_t stride, uint32_t count,
    const uint32_t *tri, uint32_t corners, uint32_t padding,
    uint32_t *source, float *uv, uint32_t *indices) {
    using namespace xatlas;
    std::unique_ptr<Atlas, decltype(&Destroy)> atlas(Create(), Destroy);
    MeshDecl mesh;
    mesh.vertexPositionData = points;
    mesh.vertexCount = count;
    mesh.vertexPositionStride = stride;
    mesh.indexCount = corners;
    mesh.indexData = tri;
    mesh.indexFormat = IndexFormat::UInt32;
    mesh.epsilon = 0;
    if (!atlas || AddMesh(atlas.get(),mesh) != AddMeshError::Success) return 0;
    PackOptions pack;
    pack.padding = padding;
    pack.resolution = 1024;
    pack.maxChartSize = 1024;
    Generate(atlas.get(), ChartOptions(), pack);
    if (atlas->atlasCount != 1 || atlas->meshCount != 1 || !atlas->width || !atlas->height) return 0;
    const auto &m = atlas->meshes[0];
    if (m.vertexCount > corners || m.indexCount != corners) return 0;
    for (uint32_t i=0;i<m.vertexCount;i++) {
        const Vertex &v = m.vertexArray[i];
        if (v.atlasIndex != 0 || v.xref >= count || !std::isfinite(v.uv[0]) || !std::isfinite(v.uv[1])) return 0;
        source[i]=v.xref;
        uv[2*i]=v.uv[0]/atlas->width;
        uv[2*i+1]=v.uv[1]/atlas->height;
    }
    for (uint32_t i=0;i<corners;i++) {
        indices[i]=m.indexArray[i];
        if (indices[i]>=m.vertexCount || source[indices[i]]!=tri[i]) return 0;
    }
    return m.vertexCount;
}

float *surface_hdr(const uint8_t *bytes, int count, int *w, int *h) {
    int channels;
    if (!stbi_is_hdr_from_memory(bytes,count) || !stbi_info_from_memory(bytes,count,w,h,&channels)
        || *w < 1 || *h < 1 || *w > 8192 || *h > 8192 || *w * *h > 16777216) return nullptr;
    return stbi_loadf_from_memory(bytes,count,w,h,&channels,3);
}

int surface_inflate(uint8_t *out, int size, const uint8_t *data, int count) {
    return stbi_zlib_decode_buffer((char*)out, size, (const char*)data, count);
}
