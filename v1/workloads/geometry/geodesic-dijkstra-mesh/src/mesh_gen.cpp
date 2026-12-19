#include "mesh_gen.hpp"
#include "glorp_shim.h"
#include "meshoptimizer.h"

#include <math.h>
#include <stdlib.h>

namespace {

static void sort_u32(uint32_t *arr, uint32_t n) {
    // Shell sort: compact, deterministic, fast for small vertex degrees
    for (uint32_t gap = n >> 1; gap > 0; gap >>= 1) {
        for (uint32_t i = gap; i < n; ++i) {
            uint32_t tmp = arr[i];
            uint32_t j = i;
            while (j >= gap && arr[j - gap] > tmp) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

static CsrMeshGraph weld_and_build_csr(const Vec3 *soup, uint32_t vert_count) {
    uint32_t *remap = static_cast<uint32_t *>(glorp_malloc(vert_count * sizeof(uint32_t)));
    size_t unique_verts = meshopt_generateVertexRemap(
        remap,
        static_cast<const unsigned int *>(nullptr),
        vert_count,
        soup,
        vert_count,
        sizeof(Vec3)
    );

    Vec3 *vertices = static_cast<Vec3 *>(glorp_malloc(unique_verts * sizeof(Vec3)));
    uint32_t *indices = static_cast<uint32_t *>(glorp_malloc(vert_count * sizeof(uint32_t)));
    meshopt_remapVertexBuffer(vertices, soup, vert_count, sizeof(Vec3), remap);
    meshopt_remapIndexBuffer(indices, static_cast<const unsigned int *>(nullptr), vert_count, remap);

    uint32_t *opt_indices = static_cast<uint32_t *>(glorp_malloc(vert_count * sizeof(uint32_t)));
    meshopt_optimizeVertexCache(opt_indices, indices, vert_count, unique_verts);

    glorp_free(indices);
    glorp_free(remap);

    // Count directed adjacency entries per vertex (6 directed half-edges per triangle)
    uint32_t *deg = static_cast<uint32_t *>(glorp_calloc(unique_verts, sizeof(uint32_t)));
    uint32_t tri_count = vert_count / 3;
    for (uint32_t t = 0; t < tri_count; ++t) {
        uint32_t a = opt_indices[t * 3 + 0];
        uint32_t b = opt_indices[t * 3 + 1];
        uint32_t c = opt_indices[t * 3 + 2];
        deg[a] += 2;
        deg[b] += 2;
        deg[c] += 2;
    }

    uint32_t *raw_row = static_cast<uint32_t *>(glorp_malloc((unique_verts + 1) * sizeof(uint32_t)));
    raw_row[0] = 0;
    for (uint32_t v = 0; v < unique_verts; ++v) {
        raw_row[v + 1] = raw_row[v] + deg[v];
        deg[v] = 0;
    }

    uint32_t total_raw = raw_row[unique_verts];
    uint32_t *raw_col = static_cast<uint32_t *>(glorp_malloc(total_raw * sizeof(uint32_t)));

    for (uint32_t t = 0; t < tri_count; ++t) {
        uint32_t a = opt_indices[t * 3 + 0];
        uint32_t b = opt_indices[t * 3 + 1];
        uint32_t c = opt_indices[t * 3 + 2];

        raw_col[raw_row[a] + (deg[a]++)] = b;
        raw_col[raw_row[a] + (deg[a]++)] = c;
        raw_col[raw_row[b] + (deg[b]++)] = c;
        raw_col[raw_row[b] + (deg[b]++)] = a;
        raw_col[raw_row[c] + (deg[c]++)] = a;
        raw_col[raw_row[c] + (deg[c]++)] = b;
    }
    glorp_free(deg);

    // Sort and deduplicate each vertex's adjacency list into compact CSR
    uint32_t *row_ptr = static_cast<uint32_t *>(glorp_malloc((unique_verts + 1) * sizeof(uint32_t)));
    row_ptr[0] = 0;
    uint32_t unique_edges = 0;
    for (uint32_t v = 0; v < unique_verts; ++v) {
        uint32_t begin = raw_row[v];
        uint32_t end = raw_row[v + 1];
        uint32_t n = end - begin;
        sort_u32(raw_col + begin, n);
        uint32_t write = 0;
        for (uint32_t i = 0; i < n; ++i) {
            uint32_t nbr = raw_col[begin + i];
            if (nbr == v) continue;
            if (write == 0 || raw_col[begin + write - 1] != nbr) {
                raw_col[begin + write] = nbr;
                write++;
            }
        }
        unique_edges += write;
        row_ptr[v + 1] = unique_edges;
    }

    uint32_t *col_idx = static_cast<uint32_t *>(glorp_malloc(unique_edges * sizeof(uint32_t)));
    float *edge_len = static_cast<float *>(glorp_malloc(unique_edges * sizeof(float)));

    for (uint32_t v = 0; v < unique_verts; ++v) {
        uint32_t dst = row_ptr[v];
        uint32_t cnt = row_ptr[v + 1] - dst;
        uint32_t src = raw_row[v];
        Vec3 pv = vertices[v];
        for (uint32_t i = 0; i < cnt; ++i) {
            uint32_t u = raw_col[src + i];
            Vec3 pu = vertices[u];
            float dx = pu.x - pv.x;
            float dy = pu.y - pv.y;
            float dz = pu.z - pv.z;
            col_idx[dst + i] = u;
            edge_len[dst + i] = sqrtf(dx * dx + dy * dy + dz * dz);
        }
    }

    glorp_free(raw_col);
    glorp_free(raw_row);

    CsrMeshGraph g{};
    g.vertex_count = static_cast<uint32_t>(unique_verts);
    g.index_count = vert_count;
    g.edge_count = unique_edges;
    g.vertices = vertices;
    g.indices = opt_indices;
    g.row_ptr = row_ptr;
    g.col_idx = col_idx;
    g.edge_len = edge_len;
    return g;
}

static Vec3 eval_torus(uint32_t iu, uint32_t iv, uint32_t u_seg, uint32_t v_seg) {
    float u = (2.0f * static_cast<float>(M_PI) * static_cast<float>(iu % u_seg)) / static_cast<float>(u_seg);
    float v = (2.0f * static_cast<float>(M_PI) * static_cast<float>(iv % v_seg)) / static_cast<float>(v_seg);
    float ripple = 0.22f * sinf(3.0f * u + 2.0f * v);
    float R = 2.4f;
    float r = 0.9f + ripple;
    float ring = R + r * cosf(v);
    return Vec3{
        ring * cosf(u),
        ring * sinf(u),
        r * sinf(v)
    };
}

static Vec3 eval_terrain(uint32_t ix, uint32_t iy, uint32_t n) {
    float fx = (static_cast<float>(ix) / static_cast<float>(n)) * 4.0f - 2.0f;
    float fy = (static_cast<float>(iy) / static_cast<float>(n)) * 4.0f - 2.0f;
    float h = 0.45f * sinf(fx * 2.5f) * cosf(fy * 2.5f) + 0.12f * (fx * fx - fy * fy);
    return Vec3{ fx, fy, h };
}

} // namespace

CsrMeshGraph build_torus_mesh(uint32_t u_seg, uint32_t v_seg) {
    uint32_t vert_count = u_seg * v_seg * 6;
    Vec3 *soup = static_cast<Vec3 *>(glorp_malloc(vert_count * sizeof(Vec3)));
    uint32_t idx = 0;
    for (uint32_t u = 0; u < u_seg; ++u) {
        for (uint32_t v = 0; v < v_seg; ++v) {
            Vec3 p00 = eval_torus(u, v, u_seg, v_seg);
            Vec3 p10 = eval_torus(u + 1, v, u_seg, v_seg);
            Vec3 p01 = eval_torus(u, v + 1, u_seg, v_seg);
            Vec3 p11 = eval_torus(u + 1, v + 1, u_seg, v_seg);
            soup[idx++] = p00;
            soup[idx++] = p10;
            soup[idx++] = p11;
            soup[idx++] = p00;
            soup[idx++] = p11;
            soup[idx++] = p01;
        }
    }
    CsrMeshGraph g = weld_and_build_csr(soup, vert_count);
    glorp_free(soup);
    return g;
}

CsrMeshGraph build_terrain_mesh(uint32_t grid_n) {
    uint32_t vert_count = grid_n * grid_n * 6;
    Vec3 *soup = static_cast<Vec3 *>(glorp_malloc(vert_count * sizeof(Vec3)));
    uint32_t idx = 0;
    for (uint32_t y = 0; y < grid_n; ++y) {
        for (uint32_t x = 0; x < grid_n; ++x) {
            Vec3 p00 = eval_terrain(x, y, grid_n);
            Vec3 p10 = eval_terrain(x + 1, y, grid_n);
            Vec3 p01 = eval_terrain(x, y + 1, grid_n);
            Vec3 p11 = eval_terrain(x + 1, y + 1, grid_n);
            soup[idx++] = p00;
            soup[idx++] = p10;
            soup[idx++] = p11;
            soup[idx++] = p00;
            soup[idx++] = p11;
            soup[idx++] = p01;
        }
    }
    CsrMeshGraph g = weld_and_build_csr(soup, vert_count);
    glorp_free(soup);
    return g;
}
