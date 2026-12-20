#ifndef GLORP_STRIPIFIER_H
#define GLORP_STRIPIFIER_H

#include <stdint.h>
#include <stdbool.h>

#define STRIP_RESTART 0xFFFFFFFFu

typedef struct {
    uint32_t num_verts;
    uint32_t num_tris;
    const uint32_t *indices; /* length 3 * num_tris */
} TriMesh;

typedef struct {
    uint32_t *strip_indices; /* output vertices separated by STRIP_RESTART */
    uint32_t strip_index_count;
    uint32_t num_strips;
    uint32_t num_swaps;
    uint32_t tunnels_applied;
    uint32_t fifo16_misses;
} StripResult;

bool stripify_tunneling(const TriMesh *mesh, StripResult *out);
bool verify_strip_roundtrip(const TriMesh *mesh, const StripResult *res);

#endif
