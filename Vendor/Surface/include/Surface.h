#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Output arrays can contain at most one vertex for each original corner.
uint32_t surface_atlas(const void *points, uint32_t stride, uint32_t count,
    const uint32_t *tri, uint32_t corners, uint32_t padding,
    uint32_t *source, float *uv, uint32_t *indices);
uint8_t *surface_decode(const uint8_t *bytes, int count, int *width, int *height);
float *surface_hdr(const uint8_t *bytes, int count, int *w, int *h);
int surface_inflate(uint8_t *out, int size, const uint8_t *data, int count);
void surface_free(void *ptr);
#ifdef __cplusplus
}
#endif
