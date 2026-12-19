#ifndef MESH_CODEC_H
#define MESH_CODEC_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    int16_t px, py, pz, pad;
    int8_t  nx, ny, nz, nw;
    uint16_t u, v;
    uint8_t r, g, b, a;
} MeshVertex;

typedef struct {
    MeshVertex *vertices;
    uint32_t *indices;
    size_t vertex_count;
    size_t index_count;
} ProcMesh;

/* Procedural mesh generators in mesh_gen.c */
void mesh_gen_grid(ProcMesh *out, size_t nx, size_t nz, uint64_t seed);
void mesh_gen_torus(ProcMesh *out, size_t rings, size_t sides, uint64_t seed);
void mesh_gen_sphere(ProcMesh *out, size_t lat, size_t lon, uint64_t seed);

/* Wasm 3.0 exception + memory64 + bulk-memory runtime helpers in exn_codec.wat */
void exn_codec_reset(void);
int32_t exn_stage_stream(const void *src, uint64_t src_len, void *dst, uint64_t dst_cap, int32_t expected_hi, int32_t decode_rc);
uint64_t exn_get_digest(void);

#endif
