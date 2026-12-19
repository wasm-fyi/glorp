#include "octree_mesh.hpp"
#include <string.h>

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

namespace amr {

static inline uint32_t fine_idx(uint32_t fx, uint32_t fy, uint32_t fz) {
    return (fz * FINE_RES + fy) * FINE_RES + fx;
}

void OctreeMesh::allocate() {
    nodes = static_cast<OctNode*>(glorp_malloc(sizeof(OctNode) * MAX_NODES));
    faces = static_cast<AmrFace*>(glorp_malloc(sizeof(AmrFace) * MAX_FACES));
    fine_to_leaf = static_cast<int32_t*>(glorp_malloc(sizeof(int32_t) * FINE_RES * FINE_RES * FINE_RES));

    leaves.node_idx = static_cast<int32_t*>(glorp_malloc(sizeof(int32_t) * MAX_LEAVES));
    leaves.cx       = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.cy       = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.cz       = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.h        = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.level    = static_cast<uint8_t*>(glorp_malloc(sizeof(uint8_t) * MAX_LEAVES));
    leaves.cell_type = static_cast<uint8_t*>(glorp_malloc(sizeof(uint8_t) * MAX_LEAVES));
    leaves.phi      = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.phi_solid = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.phi_next = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.u        = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.v        = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.w        = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.u_next   = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.v_next   = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.w_next   = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.div      = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.pressure = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    leaves.diag     = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));

    gc_nodes     = static_cast<GcNodeDesc*>(glorp_malloc(sizeof(GcNodeDesc) * MAX_NODES));
    gc_edges     = static_cast<GcEdgeDesc*>(glorp_malloc(sizeof(GcEdgeDesc) * MAX_FACES));
    query_xyz    = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES * 3));
    query_leaves = static_cast<int32_t*>(glorp_malloc(sizeof(int32_t) * MAX_LEAVES));

    node_count = 0;
    leaves.count = 0;
    face_count = 0;
    tjunction_count = 0;
}

float OctreeMesh::eval_solid_phi(float x, float y, float z) const {
    // Smooth cylindrical pillar + spherical boulder submerged near the basin floor
    float px = x - 0.68f;
    float pz = z - 0.52f;
    float cyl_r = sqrtf(px * px + pz * pz) - 0.11f;
    float cyl_y = y - 0.44f;
    float d_pillar = maxf(cyl_r, cyl_y);

    float bx = x - 0.34f;
    float by = y - 0.16f;
    float bz = z - 0.38f;
    float d_boulder = sqrtf(bx * bx + by * by + bz * bz) - 0.13f;

    return minf(d_pillar, d_boulder);
}

float OctreeMesh::eval_initial_phi(float x, float y, float z, float phase) const {
    // 1. Sloshing basin surface perturbed with 3D Perlin noise
    float n1 = stb_perlin_noise3(x * 3.5f + phase, y * 3.5f, z * 3.5f, 0, 0, 0);
    float n2 = stb_perlin_noise3(x * 7.0f, y * 7.0f + phase * 0.5f, z * 7.0f, 0, 0, 0);
    float wave = 0.24f + 0.055f * (x - 0.5f) + 0.032f * n1 + 0.012f * n2;
    float phi_basin = y - wave;

    // 2. Falling splash droplet above the basin
    float dx = x - 0.45f;
    float dy = y - 0.64f;
    float dz = z - 0.50f;
    float phi_drop = sqrtf(dx * dx + dy * dy + dz * dz) - (0.145f + 0.015f * n1);

    // 3. Dam-break water column on the left wall
    float phi_col = maxf(x - 0.27f, y - 0.56f);

    return minf(phi_basin, minf(phi_drop, phi_col));
}

int32_t OctreeMesh::alloc_node(int32_t parent, uint8_t level, uint16_t ix, uint16_t iy, uint16_t iz) {
    if (node_count >= MAX_NODES) return -1;
    int32_t idx = static_cast<int32_t>(node_count++);
    OctNode& nd = nodes[idx];
    nd.parent = parent;
    for (int c = 0; c < 8; c++) nd.children[c] = -1;
    nd.ix = ix;
    nd.iy = iy;
    nd.iz = iz;
    nd.level = level;
    nd.is_leaf = 1;
    nd.leaf_idx = -1;
    float h = 1.0f / static_cast<float>(1u << level);
    nd.h = h;
    nd.cx = (static_cast<float>(ix) + 0.5f) * h;
    nd.cy = (static_cast<float>(iy) + 0.5f) * h;
    nd.cz = (static_cast<float>(iz) + 0.5f) * h;
    return idx;
}

void OctreeMesh::subdivide_node(int32_t idx) {
    if (idx < 0 || static_cast<uint32_t>(idx) >= node_count) return;
    if (!nodes[idx].is_leaf) return;
    if (nodes[idx].level >= MAX_DEPTH) return;
    if (node_count + 8 > MAX_NODES) return;

    uint8_t child_level = static_cast<uint8_t>(nodes[idx].level + 1);
    uint16_t bx = static_cast<uint16_t>(nodes[idx].ix * 2);
    uint16_t by = static_cast<uint16_t>(nodes[idx].iy * 2);
    uint16_t bz = static_cast<uint16_t>(nodes[idx].iz * 2);

    nodes[idx].is_leaf = 0;
    for (int oct = 0; oct < 8; oct++) {
        uint16_t cx = static_cast<uint16_t>(bx + (oct & 1));
        uint16_t cy = static_cast<uint16_t>(by + ((oct >> 1) & 1));
        uint16_t cz = static_cast<uint16_t>(bz + ((oct >> 2) & 1));
        int32_t cidx = alloc_node(idx, child_level, cx, cy, cz);
        nodes[idx].children[oct] = cidx;
    }
}

int32_t OctreeMesh::find_node_at(uint8_t target_level, int32_t ix, int32_t iy, int32_t iz) const {
    int32_t limit = static_cast<int32_t>(1u << target_level);
    if (ix < 0 || iy < 0 || iz < 0 || ix >= limit || iy >= limit || iz >= limit) {
        return -1;
    }
    int32_t cur = 0;
    for (uint8_t lvl = 0; lvl < target_level; lvl++) {
        if (nodes[cur].is_leaf) return cur;
        uint32_t shift = static_cast<uint32_t>(target_level - lvl - 1);
        int oct = ((ix >> shift) & 1) | (((iy >> shift) & 1) << 1) | (((iz >> shift) & 1) << 2);
        int32_t nxt = nodes[cur].children[oct];
        if (nxt < 0) return cur;
        cur = nxt;
    }
    return cur;
}

void OctreeMesh::enforce_2to1_grading() {
    // Losasso-Gibou 2:1 balance: iterate from finest level down to MIN_DEPTH + 2.
    // Any cell at level L requires its 6 face-neighbors to exist at level >= L - 1.
    static const int8_t dx[6] = {-1, 1, 0, 0, 0, 0};
    static const int8_t dy[6] = {0, 0, -1, 1, 0, 0};
    static const int8_t dz[6] = {0, 0, 0, 0, -1, 1};

    for (int pass = 0; pass < 3; pass++) {
        bool subdivided_any = false;
        for (int lvl = static_cast<int>(MAX_DEPTH); lvl >= 2; lvl--) {
            uint32_t snapshot = node_count;
            for (uint32_t i = 0; i < snapshot; i++) {
                if (nodes[i].level != static_cast<uint8_t>(lvl)) continue;
                int32_t px = nodes[i].ix >> 1;
                int32_t py = nodes[i].iy >> 1;
                int32_t pz = nodes[i].iz >> 1;
                uint8_t parent_lvl = static_cast<uint8_t>(lvl - 1);

                for (int d = 0; d < 6; d++) {
                    int32_t nx = px + dx[d];
                    int32_t ny = py + dy[d];
                    int32_t nz = pz + dz[d];
                    int32_t nbr = find_node_at(parent_lvl, nx, ny, nz);
                    if (nbr >= 0 && nodes[nbr].is_leaf && nodes[nbr].level < parent_lvl) {
                        // Subdivide ancestor chain until neighbor reaches parent_lvl
                        int32_t cur = nbr;
                        while (cur >= 0 && nodes[cur].is_leaf && nodes[cur].level < parent_lvl) {
                            subdivide_node(cur);
                            subdivided_any = true;
                            if (nodes[cur].is_leaf) break; // hit MAX_NODES safety
                            uint32_t shift = static_cast<uint32_t>(parent_lvl - nodes[cur].level - 1);
                            int oct = ((nx >> shift) & 1)
                                    | (((ny >> shift) & 1) << 1)
                                    | (((nz >> shift) & 1) << 2);
                            cur = nodes[cur].children[oct];
                        }
                    }
                }
            }
        }
        if (!subdivided_any) break;
    }
}

void OctreeMesh::collect_leaves_and_fine_map() {
    leaves.count = 0;
    for (uint32_t i = 0; i < FINE_RES * FINE_RES * FINE_RES; i++) {
        fine_to_leaf[i] = -1;
    }

    for (uint32_t i = 0; i < node_count; i++) {
        if (!nodes[i].is_leaf) {
            nodes[i].leaf_idx = -1;
            continue;
        }
        if (leaves.count >= MAX_LEAVES) break;
        int32_t lid = static_cast<int32_t>(leaves.count++);
        nodes[i].leaf_idx = lid;
        leaves.node_idx[lid] = static_cast<int32_t>(i);
        leaves.cx[lid] = nodes[i].cx;
        leaves.cy[lid] = nodes[i].cy;
        leaves.cz[lid] = nodes[i].cz;
        leaves.h[lid]  = nodes[i].h;
        leaves.level[lid] = nodes[i].level;
        leaves.pressure[lid] = 0.0f;
        leaves.div[lid] = 0.0f;
        leaves.diag[lid] = 0.0f;

        uint32_t span = 1u << (MAX_DEPTH - nodes[i].level);
        uint32_t fx0 = static_cast<uint32_t>(nodes[i].ix) * span;
        uint32_t fy0 = static_cast<uint32_t>(nodes[i].iy) * span;
        uint32_t fz0 = static_cast<uint32_t>(nodes[i].iz) * span;
        for (uint32_t dz = 0; dz < span; dz++) {
            for (uint32_t dy = 0; dy < span; dy++) {
                uint32_t base = fine_idx(fx0, fy0 + dy, fz0 + dz);
                for (uint32_t dx = 0; dx < span; dx++) {
                    fine_to_leaf[base + dx] = lid;
                }
            }
        }
    }
}

void OctreeMesh::build_initial_scene(float time_phase) {
    build_graded_octree_from_fields(nullptr, nullptr, nullptr, nullptr, false);

    // Populate initial level set, solid SDF, and swirling splash velocity
    for (uint32_t i = 0; i < leaves.count; i++) {
        float x = leaves.cx[i];
        float y = leaves.cy[i];
        float z = leaves.cz[i];
        float phi = eval_initial_phi(x, y, z, time_phase);
        float ps  = eval_solid_phi(x, y, z);
        leaves.phi[i] = phi;
        leaves.phi_solid[i] = ps;
        leaves.cell_type[i] = (ps < 0.0f) ? 2u : ((phi < 0.0f) ? 1u : 0u);

        // Initial downward velocity on falling droplet + rotational slosh in basin
        float dx = x - 0.45f;
        float dy = y - 0.64f;
        float dz = z - 0.50f;
        float drop_r2 = dx * dx + dy * dy + dz * dz;
        float u0 = 0.35f * (0.5f - z) + 0.18f * stb_perlin_noise3(x * 4.0f, y * 4.0f, z * 4.0f, 0, 0, 0);
        float v0 = (drop_r2 < 0.045f) ? -1.45f : (-0.15f * (x - 0.5f));
        float w0 = 0.35f * (x - 0.5f) - 0.14f * stb_perlin_noise3(z * 4.0f, x * 4.0f, y * 4.0f, 0, 0, 0);
        if (leaves.cell_type[i] == 2u) {
            u0 = v0 = w0 = 0.0f;
        }
        leaves.u[i] = u0;
        leaves.v[i] = v0;
        leaves.w[i] = w0;
    }

    build_faces_and_tjunctions();
}

void OctreeMesh::build_graded_octree_from_fields(
    const float* prev_phi_fine,
    const float* prev_u_fine,
    const float* prev_v_fine,
    const float* prev_w_fine,
    bool has_prev
) {
    node_count = 0;
    alloc_node(-1, 0, 0, 0, 0);

    // Top-down adaptive refinement:
    // - Always refine down to MIN_DEPTH (level 2 = 4^3)
    // - Refine up to MAX_DEPTH (level 5 = 32^3) near free surface |phi| < 1.35 * h
    //   or near solid boundary |phi_solid| < 1.15 * h
    for (uint8_t lvl = 0; lvl < MAX_DEPTH; lvl++) {
        uint32_t snapshot = node_count;
        for (uint32_t i = 0; i < snapshot; i++) {
            if (!nodes[i].is_leaf || nodes[i].level != lvl) continue;
            bool need_refine = (lvl < MIN_DEPTH);
            if (!need_refine) {
                float x = nodes[i].cx;
                float y = nodes[i].cy;
                float z = nodes[i].cz;
                float h = nodes[i].h;
                float ps = eval_solid_phi(x, y, z);

                float phi_val;
                if (has_prev) {
                    uint32_t fx = static_cast<uint32_t>(clampf(x * static_cast<float>(FINE_RES), 0.0f, static_cast<float>(FINE_RES - 1)));
                    uint32_t fy = static_cast<uint32_t>(clampf(y * static_cast<float>(FINE_RES), 0.0f, static_cast<float>(FINE_RES - 1)));
                    uint32_t fz = static_cast<uint32_t>(clampf(z * static_cast<float>(FINE_RES), 0.0f, static_cast<float>(FINE_RES - 1)));
                    phi_val = prev_phi_fine[fine_idx(fx, fy, fz)];
                } else {
                    phi_val = eval_initial_phi(x, y, z, 0.25f);
                }

                // Refine aggressively near splashing interface and solid obstacles
                float band_surface = (lvl < 4) ? (1.55f * h) : (1.10f * h);
                float band_solid   = (lvl < 4) ? (1.25f * h) : (0.95f * h);
                if (fabsf(phi_val) < band_surface || fabsf(ps) < band_solid) {
                    need_refine = true;
                }
            }
            if (need_refine) {
                subdivide_node(static_cast<int32_t>(i));
            }
        }
    }

    enforce_2to1_grading();
    collect_leaves_and_fine_map();

    if (has_prev) {
        // Prolongate/restrict previous step's fields onto the new adaptive octree
        for (uint32_t lid = 0; lid < leaves.count; lid++) {
            int32_t ni = leaves.node_idx[lid];
            uint32_t span = 1u << (MAX_DEPTH - nodes[ni].level);
            uint32_t fx0 = static_cast<uint32_t>(nodes[ni].ix) * span;
            uint32_t fy0 = static_cast<uint32_t>(nodes[ni].iy) * span;
            uint32_t fz0 = static_cast<uint32_t>(nodes[ni].iz) * span;

            float sum_phi = 0.0f, sum_u = 0.0f, sum_v = 0.0f, sum_w = 0.0f;
            float inv_cnt = 1.0f / static_cast<float>(span * span * span);
            for (uint32_t dz = 0; dz < span; dz++) {
                for (uint32_t dy = 0; dy < span; dy++) {
                    uint32_t base = fine_idx(fx0, fy0 + dy, fz0 + dz);
                    for (uint32_t dx = 0; dx < span; dx++) {
                        uint32_t fi = base + dx;
                        sum_phi += prev_phi_fine[fi];
                        sum_u   += prev_u_fine[fi];
                        sum_v   += prev_v_fine[fi];
                        sum_w   += prev_w_fine[fi];
                    }
                }
            }
            float phi = sum_phi * inv_cnt;
            float ps = eval_solid_phi(leaves.cx[lid], leaves.cy[lid], leaves.cz[lid]);
            leaves.phi[lid] = phi;
            leaves.phi_solid[lid] = ps;
            leaves.cell_type[lid] = (ps < 0.0f) ? 2u : ((phi < 0.0f) ? 1u : 0u);
            if (leaves.cell_type[lid] == 2u) {
                leaves.u[lid] = leaves.v[lid] = leaves.w[lid] = 0.0f;
            } else {
                leaves.u[lid] = sum_u * inv_cnt;
                leaves.v[lid] = sum_v * inv_cnt;
                leaves.w[lid] = sum_w * inv_cnt;
            }
        }
        build_faces_and_tjunctions();
    }
}

void OctreeMesh::sample_to_fine_grid(
    float* phi_fine,
    float* u_fine,
    float* v_fine,
    float* w_fine
) const {
    for (uint32_t fi = 0; fi < FINE_RES * FINE_RES * FINE_RES; fi++) {
        int32_t lid = fine_to_leaf[fi];
        if (lid >= 0) {
            phi_fine[fi] = leaves.phi[lid];
            u_fine[fi]   = leaves.u[lid];
            v_fine[fi]   = leaves.v[lid];
            w_fine[fi]   = leaves.w[lid];
        } else {
            phi_fine[fi] = 1.0f;
            u_fine[fi] = v_fine[fi] = w_fine[fi] = 0.0f;
        }
    }
}

void OctreeMesh::build_faces_and_tjunctions() {
    face_count = 0;
    tjunction_count = 0;

    // For every leaf cell, emit each face ONCE:
    // - Equal-level face: emit only in +axis direction (+X, +Y, +Z) so each internal face is unique.
    // - T-junction face (this leaf is FINER than neighbor): emit in BOTH -axis and +axis directions
    //   from the fine leaf's perspective, giving the exact 4 fine-to-coarse sub-faces!
    // - Domain boundary face: emit when touching x=0, x=1, y=0, y=1, z=0, z=1.
    static const int8_t dir_vec[6][3] = {
        {-1, 0, 0}, {1, 0, 0},
        {0, -1, 0}, {0, 1, 0},
        {0, 0, -1}, {0, 0, 1}
    };
    static const uint8_t dir_axis[6] = { AXIS_X, AXIS_X, AXIS_Y, AXIS_Y, AXIS_Z, AXIS_Z };
    static const uint8_t dir_plus[6] = { 0, 1, 0, 1, 0, 1 };

    for (uint32_t lid = 0; lid < leaves.count; lid++) {
        const OctNode& nd = nodes[leaves.node_idx[lid]];
        uint32_t span = 1u << (MAX_DEPTH - nd.level);
        int32_t fx0 = static_cast<int32_t>(nd.ix * span);
        int32_t fy0 = static_cast<int32_t>(nd.iy * span);
        int32_t fz0 = static_cast<int32_t>(nd.iz * span);
        float h = nd.h;

        for (int d = 0; d < 6; d++) {
            if (face_count >= MAX_FACES) break;

            int32_t sx = fx0 + (dir_vec[d][0] > 0 ? static_cast<int32_t>(span) : (dir_vec[d][0] < 0 ? -1 : 0));
            int32_t sy = fy0 + (dir_vec[d][1] > 0 ? static_cast<int32_t>(span) : (dir_vec[d][1] < 0 ? -1 : 0));
            int32_t sz = fz0 + (dir_vec[d][2] > 0 ? static_cast<int32_t>(span) : (dir_vec[d][2] < 0 ? -1 : 0));

            float face_x = nd.cx + 0.5f * h * static_cast<float>(dir_vec[d][0]);
            float face_y = nd.cy + 0.5f * h * static_cast<float>(dir_vec[d][1]);
            float face_z = nd.cz + 0.5f * h * static_cast<float>(dir_vec[d][2]);

            // Domain boundary check
            if (sx < 0 || sy < 0 || sz < 0 ||
                sx >= static_cast<int32_t>(FINE_RES) ||
                sy >= static_cast<int32_t>(FINE_RES) ||
                sz >= static_cast<int32_t>(FINE_RES)) {
                AmrFace& f = faces[face_count++];
                f.cell_a = static_cast<int32_t>(lid);
                f.cell_b = -1;
                f.area = h * h;
                f.conductance = 0.0f;
                f.vel_n = 0.0f;
                f.fx = face_x; f.fy = face_y; f.fz = face_z;
                f.axis = dir_axis[d];
                f.is_tjunction = 0;
                f.is_boundary = 1;
                f.dir_sign = dir_plus[d] ? 1 : 0;
                continue;
            }

            int32_t nbr_lid = fine_to_leaf[fine_idx(static_cast<uint32_t>(sx), static_cast<uint32_t>(sy), static_cast<uint32_t>(sz))];
            if (nbr_lid < 0 || nbr_lid == static_cast<int32_t>(lid)) continue;

            uint8_t nbr_lvl = leaves.level[nbr_lid];
            if (nbr_lvl > nd.level) {
                // Neighbor is FINER: those 4 fine leaves will emit the T-junction faces
                continue;
            }
            if (nbr_lvl == nd.level && !dir_plus[d]) {
                // Equal-level face: only emit from the minus-side cell (+axis direction)
                continue;
            }

            // Emit face between fine/equal cell `lid` and equal/coarse cell `nbr_lid`
            AmrFace& f = faces[face_count++];
            f.cell_a = static_cast<int32_t>(lid);
            f.cell_b = nbr_lid;
            f.area = h * h;

            // Losasso-Gibou symmetric Poisson face conductance:
            //   Equal level (h_a == h_b == h): area / dist = h^2 / h = h
            //   T-junction (h_a = h, h_b = 2h): area / (0.5*(h + 2h)) = h^2 / (1.5*h) = (2/3)*h
            float h_b = leaves.h[nbr_lid];
            float dist = 0.5f * (h + h_b);
            f.conductance = f.area / dist;
            f.vel_n = 0.0f;
            f.fx = face_x; f.fy = face_y; f.fz = face_z;
            f.axis = dir_axis[d];
            f.is_tjunction = (nbr_lvl < nd.level) ? 1 : 0;
            f.is_boundary = 0;
            f.dir_sign = dir_plus[d] ? 1 : 0;
            if (f.is_tjunction) tjunction_count++;
        }
    }
}

uint32_t OctreeMesh::prepare_gc_descriptors(uint32_t* out_edge_count) {
    for (uint32_t i = 0; i < node_count; i++) {
        const OctNode& nd = nodes[i];
        GcNodeDesc& gd = gc_nodes[i];
        gd.parent = nd.parent;
        gd.leaf_idx = nd.leaf_idx;
        gd.level = nd.level;
        gd.octant = (nd.ix & 1u) | ((nd.iy & 1u) << 1) | ((nd.iz & 1u) << 2);
        if (nd.leaf_idx >= 0) {
            uint32_t lid = static_cast<uint32_t>(nd.leaf_idx);
            gd.phi = leaves.phi[lid];
            gd.pressure = leaves.pressure[lid];
            gd.div = leaves.div[lid];
            gd.diag = leaves.diag[lid];
        } else {
            gd.phi = 0.0f;
            gd.pressure = 0.0f;
            gd.div = 0.0f;
            gd.diag = 0.0f;
        }
    }

    uint32_t ec = 0;
    for (uint32_t i = 0; i < face_count; i++) {
        const AmrFace& f = faces[i];
        if (f.is_boundary || f.cell_b < 0) continue;
        if (leaves.cell_type[f.cell_a] != 1u || leaves.cell_type[f.cell_b] != 1u) continue;
        GcEdgeDesc& ge = gc_edges[ec++];
        ge.a = f.cell_a;
        ge.b = f.cell_b;
        ge.weight = f.conductance;
        ge.flags = f.is_tjunction;
    }
    *out_edge_count = ec;
    return node_count;
}

int32_t OctreeMesh::find_leaf_cpu(float x, float y, float z) const {
    float cx = clampf(x, 0.0001f, 0.9999f);
    float cy = clampf(y, 0.0001f, 0.9999f);
    float cz = clampf(z, 0.0001f, 0.9999f);
    uint32_t fx = static_cast<uint32_t>(cx * static_cast<float>(FINE_RES));
    uint32_t fy = static_cast<uint32_t>(cy * static_cast<float>(FINE_RES));
    uint32_t fz = static_cast<uint32_t>(cz * static_cast<float>(FINE_RES));
    if (fx >= FINE_RES) fx = FINE_RES - 1;
    if (fy >= FINE_RES) fy = FINE_RES - 1;
    if (fz >= FINE_RES) fz = FINE_RES - 1;
    return fine_to_leaf[fine_idx(fx, fy, fz)];
}

} // namespace amr
