#include "stripifier.h"
#include "glorp_shim.h"
#include <stdint.h>

static void build_grid_mesh(uint32_t nx, uint32_t ny, uint32_t *out_indices, uint32_t *out_nt) {
    uint32_t nt = 0;
    for (uint32_t y = 0; y < ny; y++) {
        for (uint32_t x = 0; x < nx; x++) {
            uint32_t i0 = y * (nx + 1u) + x;
            uint32_t i1 = i0 + 1u;
            uint32_t i2 = i0 + (nx + 1u);
            uint32_t i3 = i2 + 1u;
            if ((x + y) & 1u) {
                out_indices[nt * 3u + 0] = i0;
                out_indices[nt * 3u + 1] = i1;
                out_indices[nt * 3u + 2] = i3;
                nt++;
                out_indices[nt * 3u + 0] = i0;
                out_indices[nt * 3u + 1] = i3;
                out_indices[nt * 3u + 2] = i2;
                nt++;
            } else {
                out_indices[nt * 3u + 0] = i0;
                out_indices[nt * 3u + 1] = i1;
                out_indices[nt * 3u + 2] = i2;
                nt++;
                out_indices[nt * 3u + 1] = i3;
                out_indices[nt * 3u + 0] = i1;
                out_indices[nt * 3u + 2] = i2;
                nt++;
            }
        }
    }
    *out_nt = nt;
}

static void build_icosphere_like_torus(uint32_t nu, uint32_t nv, uint32_t *out_indices, uint32_t *out_nt) {
    uint32_t nt = 0;
    for (uint32_t iv = 0; iv < nv; iv++) {
        uint32_t iv_next = (iv + 1u) % nv;
        for (uint32_t iu = 0; iu < nu; iu++) {
            uint32_t iu_next = (iu + 1u) % nu;
            uint32_t i0 = iv * nu + iu;
            uint32_t i1 = iv * nu + iu_next;
            uint32_t i2 = iv_next * nu + iu;
            uint32_t i3 = iv_next * nu + iu_next;
            out_indices[nt * 3u + 0] = i0;
            out_indices[nt * 3u + 1] = i1;
            out_indices[nt * 3u + 2] = i3;
            nt++;
            out_indices[nt * 3u + 0] = i0;
            out_indices[nt * 3u + 1] = i3;
            out_indices[nt * 3u + 2] = i2;
            nt++;
        }
    }
    *out_nt = nt;
}

static bool verify_kat(void) {
    /* 1. Classic 4-quad (8-triangle) strip fan/grid */
    uint32_t idx[24];
    uint32_t nt = 0;
    build_grid_mesh(2, 2, idx, &nt);
    TriMesh m = { 9, nt, idx };
    StripResult res;
    if (!stripify_tunneling(&m, &res)) return false;
    if (!verify_strip_roundtrip(&m, &res)) return false;
    /* Tunneling must merge initial 4 pairs down into 1 or 2 strips */
    if (res.num_strips > 2 || res.tunnels_applied == 0) return false;
    return true;
}

static uint64_t hash_strip_result(uint64_t acc, const StripResult *res) {
    acc = glorp_fnv1a64_u64(acc, res->strip_index_count);
    acc = glorp_fnv1a64_u64(acc, res->num_strips);
    acc = glorp_fnv1a64_u64(acc, res->num_swaps);
    acc = glorp_fnv1a64_u64(acc, res->tunnels_applied);
    acc = glorp_fnv1a64_u64(acc, res->fifo16_misses);
    for (uint32_t i = 0; i < res->strip_index_count; i++) {
        acc = glorp_fnv1a64_u64(acc, res->strip_indices[i]);
    }
    return acc;
}

uint32_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_kat()) {
        return 0xDEAD0001u;
    }

    uint64_t acc = glorp_fnv1a64_init();

    /* 1. 18x18 checkerboard-triangulated terrain patch (648 tris) */
    {
        uint32_t *idx = (uint32_t *)glorp_malloc(sizeof(uint32_t) * 18u * 18u * 6u);
        uint32_t nt = 0;
        build_grid_mesh(18, 18, idx, &nt);
        TriMesh m = { 19u * 19u, nt, idx };
        StripResult res;
        if (!stripify_tunneling(&m, &res)) return 0xDEAD0002u;
        if (!verify_strip_roundtrip(&m, &res)) return 0xDEAD0003u;
        acc = hash_strip_result(acc, &res);
    }

    /* 2. Closed 24x12 torus manifold mesh (576 tris) */
    {
        uint32_t *idx = (uint32_t *)glorp_malloc(sizeof(uint32_t) * 24u * 12u * 6u);
        uint32_t nt = 0;
        build_icosphere_like_torus(24, 12, idx, &nt);
        TriMesh m = { 24u * 12u, nt, idx };
        StripResult res;
        if (!stripify_tunneling(&m, &res)) return 0xDEAD0004u;
        if (!verify_strip_roundtrip(&m, &res)) return 0xDEAD0005u;
        acc = hash_strip_result(acc, &res);
    }

    /* 3. Shuffled-triangle-order 14x14 mesh (392 tris) to stress arbitrary dual-graph traversal */
    {
        uint32_t *idx = (uint32_t *)glorp_malloc(sizeof(uint32_t) * 14u * 14u * 6u);
        uint32_t nt = 0;
        build_grid_mesh(14, 14, idx, &nt);
        uint64_t rng = 0x54554E4E454C494EULL;
        for (uint32_t i = nt - 1u; i > 0; i--) {
            uint32_t j = (uint32_t)(glorp_splitmix64(&rng) % (uint64_t)(i + 1u));
            for (int k = 0; k < 3; k++) {
                uint32_t tmp = idx[i * 3u + k];
                idx[i * 3u + k] = idx[j * 3u + k];
                idx[j * 3u + k] = tmp;
            }
        }
        TriMesh m = { 15u * 15u, nt, idx };
        StripResult res;
        if (!stripify_tunneling(&m, &res)) return 0xDEAD0006u;
        if (!verify_strip_roundtrip(&m, &res)) return 0xDEAD0007u;
        acc = hash_strip_result(acc, &res);
    }

    return (uint32_t)(acc ^ (acc >> 32));
}
