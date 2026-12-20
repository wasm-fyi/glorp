#include "bsp_world.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace bsp {

static constexpr float BSP_EPS = 0.01f;

static uint16_t add_plane(BspWorld* w, const Vec3& normal, float dist) {
    for (uint32_t i = 0; i < w->num_planes; i++) {
        const BspPlane& p = w->planes[i];
        if (fabsf(p.normal.x - normal.x) < 1e-4f &&
            fabsf(p.normal.y - normal.y) < 1e-4f &&
            fabsf(p.normal.z - normal.z) < 1e-4f &&
            fabsf(p.dist - dist) < 1e-3f) {
            return static_cast<uint16_t>(i);
        }
    }
    uint16_t idx = static_cast<uint16_t>(w->num_planes++);
    int32_t t = 3;
    if (fabsf(normal.x) > 0.999f) t = 0;
    else if (fabsf(normal.y) > 0.999f) t = 1;
    else if (fabsf(normal.z) > 0.999f) t = 2;
    w->planes[idx] = {normal, dist, t};
    return idx;
}

static Winding make_base_winding_for_plane(const BspPlane& p, float half_extent) {
    Vec3 up = {0.0f, 0.0f, 1.0f};
    if (fabsf(p.normal.z) > 0.9f) up = {1.0f, 0.0f, 0.0f};
    Vec3 right = normalize(cross(up, p.normal));
    Vec3 fwd = normalize(cross(p.normal, right));
    Vec3 org = p.normal * p.dist;

    Winding w;
    w.count = 4;
    w.p[0] = org - right * half_extent + fwd * half_extent;
    w.p[1] = org + right * half_extent + fwd * half_extent;
    w.p[2] = org + right * half_extent - fwd * half_extent;
    w.p[3] = org - right * half_extent - fwd * half_extent;
    return w;
}

static Winding clip_winding_by_plane(const Winding& in, const Vec3& normal, float dist, bool keep_front) {
    Winding out;
    out.count = 0;
    if (in.count < 3) return out;

    float dists[18];
    int sides[18];
    for (uint32_t i = 0; i < in.count; i++) {
        float d = dot(in.p[i], normal) - dist;
        if (!keep_front) d = -d;
        dists[i] = d;
        if (d > BSP_EPS) sides[i] = 1;
        else if (d < -BSP_EPS) sides[i] = -1;
        else sides[i] = 0;
    }
    dists[in.count] = dists[0];
    sides[in.count] = sides[0];

    for (uint32_t i = 0; i < in.count; i++) {
        const Vec3& p1 = in.p[i];
        const Vec3& p2 = in.p[(i + 1) % in.count];
        if (sides[i] >= 0) {
            if (out.count < 16) out.p[out.count++] = p1;
        }
        if (sides[i] != 0 && sides[i + 1] != 0 && sides[i] != sides[i + 1]) {
            float frac = dists[i] / (dists[i] - dists[i + 1]);
            if (out.count < 16) {
                out.p[out.count++] = p1 + (p2 - p1) * frac;
            }
        }
    }
    return out;
}

static void clip_winding_to_box(Winding& w, const Vec3& bmin, const Vec3& bmax) {
    w = clip_winding_by_plane(w, {1, 0, 0}, bmin.x, true);
    w = clip_winding_by_plane(w, {1, 0, 0}, bmax.x, false);
    w = clip_winding_by_plane(w, {0, 1, 0}, bmin.y, true);
    w = clip_winding_by_plane(w, {0, 1, 0}, bmax.y, false);
    w = clip_winding_by_plane(w, {0, 0, 1}, bmin.z, true);
    w = clip_winding_by_plane(w, {0, 0, 1}, bmax.z, false);
}

// Architectural 4x4 grid of rooms on X-Y with staggered doorways, corridors, and central pillars
static uint32_t generate_arena_brushes(BrushBox* out, uint32_t max_brushes) {
    uint32_t n = 0;
    auto push = [&](Vec3 mn, Vec3 mx, uint8_t mat) {
        if (n < max_brushes) out[n++] = {mn, mx, mat};
    };

    // Outer bounds: X in [-32, 32], Y in [-32, 32], Z in [0, 12]
    // Floor and ceiling
    push({-32.0f, -32.0f, -2.0f}, {32.0f, 32.0f, 0.0f}, 1);
    push({-32.0f, -32.0f, 12.0f}, {32.0f, 32.0f, 14.0f}, 2);
    // Outer perimeter walls
    push({-34.0f, -32.0f, 0.0f}, {-32.0f, 32.0f, 12.0f}, 3);
    push({32.0f, -32.0f, 0.0f}, {34.0f, 32.0f, 12.0f}, 3);
    push({-32.0f, -34.0f, 0.0f}, {32.0f, -32.0f, 12.0f}, 3);
    push({-32.0f, 32.0f, 0.0f}, {32.0f, 34.0f, 12.0f}, 3);

    // 4x4 rooms, each 16x16 units: centers at -24, -8, +8, +24
    // Internal vertical dividers at x = -16, 0, +16 and y = -16, 0, +16 (thickness 2.0)
    // Staggered doorways so long-range visibility is blocked cleanly by BSP leaves!
    const float div_coords[3] = {-16.0f, 0.0f, 16.0f};
    for (int d = 0; d < 3; d++) {
        float x = div_coords[d];
        for (int seg = 0; seg < 4; seg++) {
            float y0 = -32.0f + seg * 16.0f;
            float y1 = y0 + 16.0f;
            // Alternate doorway offset (near low end vs high end of each 16-unit wall)
            bool has_door = ((d + seg) % 2 == 0) || (seg == 1 && d == 1) || (seg == 2 && d == 0);
            if (!has_door) {
                push({x - 1.0f, y0 + 1.0f, 0.0f}, {x + 1.0f, y1 - 1.0f, 12.0f}, 4);
            } else {
                float door_center = (seg & 1) ? (y0 + 11.0f) : (y0 + 5.0f);
                float d0 = door_center - 2.5f;
                float d1 = door_center + 2.5f;
                if (d0 > y0 + 1.0f) {
                    push({x - 1.0f, y0 + 1.0f, 0.0f}, {x + 1.0f, d0, 12.0f}, 4);
                }
                if (d1 < y1 - 1.0f) {
                    push({x - 1.0f, d1, 0.0f}, {x + 1.0f, y1 - 1.0f, 12.0f}, 4);
                }
                // Lintel above doorway (z in [7, 12])
                push({x - 1.0f, d0, 7.0f}, {x + 1.0f, d1, 12.0f}, 5);
            }
        }
    }

    for (int d = 0; d < 3; d++) {
        float y = div_coords[d];
        for (int seg = 0; seg < 4; seg++) {
            float x0 = -32.0f + seg * 16.0f;
            float x1 = x0 + 16.0f;
            bool has_door = ((d + seg + 1) % 2 == 0) || (seg == 0 && d == 2);
            if (!has_door) {
                push({x0 + 1.0f, y - 1.0f, 0.0f}, {x1 - 1.0f, y + 1.0f, 12.0f}, 6);
            } else {
                float door_center = (seg & 1) ? (x0 + 5.0f) : (x0 + 11.0f);
                float d0 = door_center - 2.5f;
                float d1 = door_center + 2.5f;
                if (d0 > x0 + 1.0f) {
                    push({x0 + 1.0f, y - 1.0f, 0.0f}, {d0, y + 1.0f, 12.0f}, 6);
                }
                if (d1 < x1 - 1.0f) {
                    push({d1, y - 1.0f, 0.0f}, {x1 - 1.0f, y + 1.0f, 12.0f}, 6);
                }
                push({d0, y - 1.0f, 7.0f}, {d1, y + 1.0f, 12.0f}, 5);
            }
        }
    }

    // Architectural pillars & raised crates inside select rooms for intra-room occlusion
    const float room_centers[4] = {-24.0f, -8.0f, 8.0f, 24.0f};
    for (int rx = 0; rx < 4; rx++) {
        for (int ry = 0; ry < 4; ry++) {
            float cx = room_centers[rx];
            float cy = room_centers[ry];
            if (((rx ^ ry) & 1) == 0) {
                push({cx - 1.5f, cy - 1.5f, 0.0f}, {cx + 1.5f, cy + 1.5f, 12.0f}, 7);
            } else {
                push({cx - 2.0f, cy - 2.0f, 0.0f}, {cx + 2.0f, cy + 2.0f, 3.5f}, 8);
            }
        }
    }
    return n;
}

static bool box_contains_point(const BrushBox& b, const Vec3& p) {
    return p.x > b.mins.x + BSP_EPS && p.x < b.maxs.x - BSP_EPS &&
           p.y > b.mins.y + BSP_EPS && p.y < b.maxs.y - BSP_EPS &&
           p.z > b.mins.z + BSP_EPS && p.z < b.maxs.z - BSP_EPS;
}

static bool boxes_overlap(const Vec3& a0, const Vec3& a1, const Vec3& b0, const Vec3& b1) {
    return a0.x < b1.x - BSP_EPS && a1.x > b0.x + BSP_EPS &&
           a0.y < b1.y - BSP_EPS && a1.y > b0.y + BSP_EPS &&
           a0.z < b1.z - BSP_EPS && a1.z > b0.z + BSP_EPS;
}

struct SplitCandidate {
    int32_t axis;
    float pos;
    int32_t score;
};

static int32_t build_bsp_recursive(
    BspWorld* w,
    const BrushBox* brushes,
    uint32_t num_brushes,
    const Vec3& mins,
    const Vec3& maxs,
    int depth
) {
    // Check if the region is completely inside any single solid brush
    Vec3 center = (mins + maxs) * 0.5f;
    for (uint32_t i = 0; i < num_brushes; i++) {
        if (mins.x >= brushes[i].mins.x - BSP_EPS && maxs.x <= brushes[i].maxs.x + BSP_EPS &&
            mins.y >= brushes[i].mins.y - BSP_EPS && maxs.y <= brushes[i].maxs.y + BSP_EPS &&
            mins.z >= brushes[i].mins.z - BSP_EPS && maxs.z <= brushes[i].maxs.z + BSP_EPS) {
            uint32_t leaf_idx = w->num_leaves++;
            BspLeaf& lf = w->leaves[leaf_idx];
            lf.contents = CONTENTS_SOLID;
            lf.cluster = -1;
            lf.mins = mins;
            lf.maxs = maxs;
            lf.first_face = 0;
            lf.num_faces = 0;
            lf.first_portal_ref = 0;
            lf.num_portal_refs = 0;
            lf.vis_offset = -1;
            return ~static_cast<int32_t>(leaf_idx);
        }
    }

    // Check if any brush overlaps this volume
    uint32_t overlapping = 0;
    for (uint32_t i = 0; i < num_brushes; i++) {
        if (boxes_overlap(mins, maxs, brushes[i].mins, brushes[i].maxs)) {
            overlapping++;
        }
    }

    if (overlapping == 0 || depth >= 14 || w->num_nodes + 4 >= MAX_NODES || w->num_leaves + 4 >= MAX_LEAVES) {
        uint32_t leaf_idx = w->num_leaves++;
        BspLeaf& lf = w->leaves[leaf_idx];
        bool solid = false;
        for (uint32_t i = 0; i < num_brushes; i++) {
            if (box_contains_point(brushes[i], center)) {
                solid = true;
                break;
            }
        }
        lf.contents = solid ? CONTENTS_SOLID : CONTENTS_EMPTY;
        lf.cluster = solid ? -1 : static_cast<int32_t>(w->num_clusters++);
        lf.mins = mins;
        lf.maxs = maxs;
        lf.first_face = static_cast<uint16_t>(w->num_faces);
        lf.num_faces = 0;
        lf.first_portal_ref = 0;
        lf.num_portal_refs = 0;
        lf.vis_offset = -1;
        return ~static_cast<int32_t>(leaf_idx);
    }

    // Choose an axis-aligned split plane coincident with an overlapping brush face
    SplitCandidate best = {-1, 0.0f, 0x3fffffff};
    for (uint32_t i = 0; i < num_brushes; i++) {
        if (!boxes_overlap(mins, maxs, brushes[i].mins, brushes[i].maxs)) continue;
        const float cand_x[2] = {brushes[i].mins.x, brushes[i].maxs.x};
        const float cand_y[2] = {brushes[i].mins.y, brushes[i].maxs.y};
        const float cand_z[2] = {brushes[i].mins.z, brushes[i].maxs.z};

        auto eval_cand = [&](int32_t axis, float pos) {
            float lo = (axis == 0) ? mins.x : (axis == 1 ? mins.y : mins.z);
            float hi = (axis == 0) ? maxs.x : (axis == 1 ? maxs.y : maxs.z);
            if (pos <= lo + BSP_EPS || pos >= hi - BSP_EPS) return;
            int32_t left_cnt = 0, right_cnt = 0, split_cnt = 0;
            for (uint32_t j = 0; j < num_brushes; j++) {
                if (!boxes_overlap(mins, maxs, brushes[j].mins, brushes[j].maxs)) continue;
                float b0 = (axis == 0) ? brushes[j].mins.x : (axis == 1 ? brushes[j].mins.y : brushes[j].mins.z);
                float b1 = (axis == 0) ? brushes[j].maxs.x : (axis == 1 ? brushes[j].maxs.y : brushes[j].maxs.z);
                if (b1 <= pos + BSP_EPS) left_cnt++;
                else if (b0 >= pos - BSP_EPS) right_cnt++;
                else split_cnt++;
            }
            float mid = 0.5f * (lo + hi);
            int32_t bal = left_cnt - right_cnt;
            if (bal < 0) bal = -bal;
            int32_t center_pen = static_cast<int32_t>(fabsf(pos - mid) * 0.25f);
            int32_t score = split_cnt * 6 + bal * 2 + center_pen;
            if (score < best.score) {
                best = {axis, pos, score};
            }
        };

        for (int k = 0; k < 2; k++) {
            eval_cand(0, cand_x[k]);
            eval_cand(1, cand_y[k]);
            eval_cand(2, cand_z[k]);
        }
    }

    if (best.axis < 0) {
        uint32_t leaf_idx = w->num_leaves++;
        BspLeaf& lf = w->leaves[leaf_idx];
        lf.contents = CONTENTS_EMPTY;
        lf.cluster = static_cast<int32_t>(w->num_clusters++);
        lf.mins = mins;
        lf.maxs = maxs;
        lf.first_face = static_cast<uint16_t>(w->num_faces);
        lf.num_faces = 0;
        lf.first_portal_ref = 0;
        lf.num_portal_refs = 0;
        lf.vis_offset = -1;
        return ~static_cast<int32_t>(leaf_idx);
    }

    Vec3 normal = {0, 0, 0};
    if (best.axis == 0) normal.x = 1.0f;
    else if (best.axis == 1) normal.y = 1.0f;
    else normal.z = 1.0f;

    uint16_t plane_idx = add_plane(w, normal, best.pos);
    uint32_t node_idx = w->num_nodes++;
    w->nodes[node_idx].plane_idx = static_cast<int32_t>(plane_idx);
    w->nodes[node_idx].mins = mins;
    w->nodes[node_idx].maxs = maxs;

    Vec3 front_mins = mins, front_maxs = maxs;
    Vec3 back_mins = mins, back_maxs = maxs;
    if (best.axis == 0) {
        front_mins.x = best.pos;
        back_maxs.x = best.pos;
    } else if (best.axis == 1) {
        front_mins.y = best.pos;
        back_maxs.y = best.pos;
    } else {
        front_mins.z = best.pos;
        back_maxs.z = best.pos;
    }

    // child[0] = front (pos >= dist), child[1] = back (pos < dist)
    w->nodes[node_idx].children[0] = build_bsp_recursive(w, brushes, num_brushes, front_mins, front_maxs, depth + 1);
    w->nodes[node_idx].children[1] = build_bsp_recursive(w, brushes, num_brushes, back_mins, back_maxs, depth + 1);
    return static_cast<int32_t>(node_idx);
}

static void emit_leaf_faces_and_portals(BspWorld* w, const BrushBox* brushes, uint32_t num_brushes) {
    // Pairwise convex leaf boundary test: for every pair of leaves sharing a face on a coordinate plane,
    // if one is empty and the other is solid, emit a BspFace on the empty leaf facing into the room;
    // if both are empty, emit a bidirectional BspPortal!
    const Vec3 normals[6] = {
        {1, 0, 0}, {-1, 0, 0},
        {0, 1, 0}, {0, -1, 0},
        {0, 0, 1}, {0, 0, -1},
    };

    for (uint32_t i = 0; i < w->num_leaves; i++) {
        BspLeaf& la = w->leaves[i];
        if (la.contents != CONTENTS_EMPTY) continue;
        la.first_face = static_cast<uint16_t>(w->num_faces);
        la.num_faces = 0;

        for (uint32_t j = 0; j < w->num_leaves; j++) {
            if (i == j) continue;
            const BspLeaf& lb = w->leaves[j];

            // Check if la and lb share a 2D interface
            for (int side = 0; side < 6; side++) {
                float a_face = (side == 0) ? la.maxs.x : (side == 1 ? la.mins.x :
                               (side == 2 ? la.maxs.y : (side == 3 ? la.mins.y :
                               (side == 4 ? la.maxs.z : la.mins.z))));
                float b_face = (side == 0) ? lb.mins.x : (side == 1 ? lb.maxs.x :
                               (side == 2 ? lb.mins.y : (side == 3 ? lb.maxs.y :
                               (side == 4 ? lb.mins.z : lb.maxs.z))));
                if (fabsf(a_face - b_face) > BSP_EPS) continue;

                // Compute 2D overlap rectangle on the other two axes
                Vec3 omin = {
                    la.mins.x > lb.mins.x ? la.mins.x : lb.mins.x,
                    la.mins.y > lb.mins.y ? la.mins.y : lb.mins.y,
                    la.mins.z > lb.mins.z ? la.mins.z : lb.mins.z,
                };
                Vec3 omax = {
                    la.maxs.x < lb.maxs.x ? la.maxs.x : lb.maxs.x,
                    la.maxs.y < lb.maxs.y ? la.maxs.y : lb.maxs.y,
                    la.maxs.z < lb.maxs.z ? la.maxs.z : lb.maxs.z,
                };
                int axis = side >> 1;
                bool valid = true;
                if (axis != 0 && omax.x - omin.x <= BSP_EPS) valid = false;
                if (axis != 1 && omax.y - omin.y <= BSP_EPS) valid = false;
                if (axis != 2 && omax.z - omin.z <= BSP_EPS) valid = false;
                if (!valid) continue;

                Vec3 n_inward = normals[side ^ 1]; // points into empty leaf la
                float pdist = dot(n_inward, Vec3{
                    axis == 0 ? a_face : omin.x,
                    axis == 1 ? a_face : omin.y,
                    axis == 2 ? a_face : omin.z,
                });
                uint16_t pidx = add_plane(w, n_inward, pdist);

                Winding poly = make_base_winding_for_plane(w->planes[pidx], 40.0f);
                if (axis == 0) { omin.x = a_face - 0.1f; omax.x = a_face + 0.1f; }
                if (axis == 1) { omin.y = a_face - 0.1f; omax.y = a_face + 0.1f; }
                if (axis == 2) { omin.z = a_face - 0.1f; omax.z = a_face + 0.1f; }
                clip_winding_to_box(poly, omin, omax);
                if (poly.count < 3) continue;

                if (lb.contents == CONTENTS_SOLID) {
                    if (w->num_faces < MAX_FACES && w->num_face_verts + poly.count <= MAX_FACE_VERTS) {
                        uint8_t mat = 1;
                        Vec3 probe = (lb.mins + lb.maxs) * 0.5f;
                        for (uint32_t b = 0; b < num_brushes; b++) {
                            if (box_contains_point(brushes[b], probe)) {
                                mat = brushes[b].material_id;
                                break;
                            }
                        }
                        BspFace& f = w->faces[w->num_faces++];
                        f.first_vert = static_cast<uint16_t>(w->num_face_verts);
                        f.num_verts = static_cast<uint16_t>(poly.count);
                        f.plane_idx = pidx;
                        f.material_id = mat;
                        f.light_base = static_cast<uint8_t>(140 + ((i * 37 + side * 19) & 0x3F));
                        f.normal = n_inward;
                        for (uint32_t v = 0; v < poly.count; v++) {
                            w->face_verts[w->num_face_verts++] = poly.p[v];
                        }
                        la.num_faces++;
                    }
                } else if (i < j && w->num_portals < MAX_PORTALS) {
                    BspPortal& pt = w->portals[w->num_portals++];
                    pt.num_verts = static_cast<uint16_t>(poly.count > MAX_PORTAL_VERTS ? MAX_PORTAL_VERTS : poly.count);
                    Vec3 ctr = {0, 0, 0};
                    for (uint32_t v = 0; v < pt.num_verts; v++) {
                        pt.verts[v] = poly.p[v];
                        ctr = ctr + poly.p[v];
                    }
                    ctr = ctr * (1.0f / static_cast<float>(pt.num_verts));
                    float rad = 0.0f;
                    for (uint32_t v = 0; v < pt.num_verts; v++) {
                        float d = length(pt.verts[v] - ctr);
                        if (d > rad) rad = d;
                    }
                    pt.center = ctr;
                    pt.radius = rad;
                    pt.leaf_front = static_cast<int32_t>(i);
                    pt.leaf_back = static_cast<int32_t>(j);
                    pt.plane_idx = pidx;
                }
            }
        }
    }

    // Build leaf -> portal index table
    for (uint32_t i = 0; i < w->num_leaves; i++) {
        BspLeaf& lf = w->leaves[i];
        lf.first_portal_ref = static_cast<uint16_t>(w->num_portal_refs);
        lf.num_portal_refs = 0;
        if (lf.contents != CONTENTS_EMPTY) continue;
        for (uint32_t p = 0; p < w->num_portals; p++) {
            const BspPortal& pt = w->portals[p];
            if (pt.leaf_front == static_cast<int32_t>(i) || pt.leaf_back == static_cast<int32_t>(i)) {
                if (w->num_portal_refs < MAX_PORTAL_REFS) {
                    w->leaf_portal_refs[w->num_portal_refs++] = static_cast<uint16_t>(p);
                    lf.num_portal_refs++;
                }
            }
        }
    }
}

// Clip a portal winding by a separating frustum constructed from source portal & pass portal
static bool portal_visible_through_frustum(const BspPortal& src, const BspPortal& pass, const BspPortal& target) {
    // Fast sphere-cone rejection + plane separator check:
    // If all vertices of target lie strictly behind pass relative to src, reject.
    Vec3 dir_sp = normalize(pass.center - src.center);
    Vec3 dir_st = target.center - src.center;
    float dist_st = length(dir_st);
    if (dist_st < 1e-4f) return true;
    float dist_sp = length(pass.center - src.center);
    if (dist_st + target.radius < dist_sp - pass.radius) return false;

    // Construct anti-penumbra planes from each edge of pass and extreme vertices of src
    // Simplified separating plane test: check if target has any vertex in front of pass's plane
    // oriented from src->pass
    float sign_src = dot(src.center - pass.center, dir_sp);
    if (sign_src > -1e-4f) return true;

    // Check every edge of pass portal combined with closest/farthest vertex of src
    for (uint32_t e = 0; e < pass.num_verts; e++) {
        const Vec3& p0 = pass.verts[e];
        const Vec3& p1 = pass.verts[(e + 1) % pass.num_verts];
        Vec3 edge = p1 - p0;
        if (length(edge) < 1e-4f) continue;

        // Pick src vertex most opposite to form widest frustum plane
        for (uint32_t sv = 0; sv < src.num_verts; sv += 2) {
            Vec3 n = cross(p0 - src.verts[sv], edge);
            float nl = length(n);
            if (nl < 1e-4f) continue;
            n = n * (1.0f / nl);
            float d = dot(n, src.verts[sv]);

            // Orient n so pass center is on positive side
            if (dot(n, pass.center) - d < -1e-3f) {
                n = n * -1.0f;
                d = -d;
            }
            // Ensure all src vertices are on the non-positive side (forming an anti-penumbra)
            bool valid_sep = true;
            for (uint32_t k = 0; k < src.num_verts; k++) {
                if (dot(n, src.verts[k]) - d > 0.05f) {
                    valid_sep = false;
                    break;
                }
            }
            if (!valid_sep) continue;

            // If every vertex of target is strictly on the negative side of this frustum plane, target is occluded!
            bool any_in = false;
            for (uint32_t tv = 0; tv < target.num_verts; tv++) {
                if (dot(n, target.verts[tv]) - d >= -0.02f) {
                    any_in = true;
                    break;
                }
            }
            if (!any_in) return false;
        }
    }
    return true;
}

static void compute_portal_pvs(BspWorld* w) {
    uint32_t row_bytes = (w->num_clusters + 7) >> 3;
    w->vis_row_bytes = row_bytes;
    w->raw_pvs = static_cast<uint8_t*>(glorp_malloc(w->num_clusters * row_bytes));
    memset(w->raw_pvs, 0, w->num_clusters * row_bytes);

    // Vis flood state per cluster
    uint8_t* visited = static_cast<uint8_t*>(glorp_malloc(w->num_leaves));
    int32_t* queue_leaf = static_cast<int32_t*>(glorp_malloc(w->num_leaves * sizeof(int32_t)));
    int32_t* queue_portal = static_cast<int32_t*>(glorp_malloc(w->num_leaves * sizeof(int32_t)));

    for (uint32_t src_leaf = 0; src_leaf < w->num_leaves; src_leaf++) {
        const BspLeaf& sl = w->leaves[src_leaf];
        if (sl.contents != CONTENTS_EMPTY || sl.cluster < 0) continue;

        uint8_t* row = w->raw_pvs + static_cast<uint32_t>(sl.cluster) * row_bytes;
        row[sl.cluster >> 3] |= static_cast<uint8_t>(1u << (sl.cluster & 7));

        for (uint16_t sp_i = 0; sp_i < sl.num_portal_refs; sp_i++) {
            uint16_t src_pidx = w->leaf_portal_refs[sl.first_portal_ref + sp_i];
            const BspPortal& src_portal = w->portals[src_pidx];
            int32_t first_neighbor = (src_portal.leaf_front == static_cast<int32_t>(src_leaf))
                                         ? src_portal.leaf_back
                                         : src_portal.leaf_front;
            if (first_neighbor < 0) continue;

            memset(visited, 0, w->num_leaves);
            visited[src_leaf] = 1;
            visited[first_neighbor] = 1;

            int32_t qh = 0, qt = 0;
            queue_leaf[qt] = first_neighbor;
            queue_portal[qt] = static_cast<int32_t>(src_pidx);
            qt++;

            while (qh < qt) {
                int32_t cur_leaf = queue_leaf[qh];
                int32_t enter_pidx = queue_portal[qh];
                qh++;

                const BspLeaf& cl = w->leaves[cur_leaf];
                if (cl.cluster >= 0) {
                    row[cl.cluster >> 3] |= static_cast<uint8_t>(1u << (cl.cluster & 7));
                }

                const BspPortal& enter_portal = w->portals[enter_pidx];
                for (uint16_t pi = 0; pi < cl.num_portal_refs; pi++) {
                    uint16_t next_pidx = w->leaf_portal_refs[cl.first_portal_ref + pi];
                    if (static_cast<int32_t>(next_pidx) == enter_pidx) continue;
                    const BspPortal& next_portal = w->portals[next_pidx];
                    int32_t next_leaf = (next_portal.leaf_front == cur_leaf)
                                            ? next_portal.leaf_back
                                            : next_portal.leaf_front;
                    if (next_leaf < 0 || visited[next_leaf]) continue;

                    // Must see next_portal through src_portal and enter_portal
                    if (!portal_visible_through_frustum(src_portal, enter_portal, next_portal)) {
                        continue;
                    }
                    visited[next_leaf] = 1;
                    queue_leaf[qt] = next_leaf;
                    queue_portal[qt] = static_cast<int32_t>(next_pidx);
                    qt++;
                }
            }
        }
    }

    // Symmetrize PVS bitset (if A sees B, ensure B sees A)
    for (uint32_t a = 0; a < w->num_clusters; a++) {
        uint8_t* ra = w->raw_pvs + a * row_bytes;
        for (uint32_t b = a + 1; b < w->num_clusters; b++) {
            uint8_t* rb = w->raw_pvs + b * row_bytes;
            bool ab = (ra[b >> 3] & (1u << (b & 7))) != 0;
            bool ba = (rb[a >> 3] & (1u << (a & 7))) != 0;
            if (ab || ba) {
                ra[b >> 3] |= static_cast<uint8_t>(1u << (b & 7));
                rb[a >> 3] |= static_cast<uint8_t>(1u << (a & 7));
            }
        }
    }

    // Quake-style zero-run-length compression (CompressVis)
    w->vis_data_len = 0;
    for (uint32_t l = 0; l < w->num_leaves; l++) {
        BspLeaf& lf = w->leaves[l];
        if (lf.cluster < 0) continue;
        lf.vis_offset = static_cast<int32_t>(w->vis_data_len);
        const uint8_t* row = w->raw_pvs + static_cast<uint32_t>(lf.cluster) * row_bytes;
        for (uint32_t j = 0; j < row_bytes; j++) {
            uint8_t b = row[j];
            if (w->vis_data_len < MAX_VIS_BYTES) {
                w->vis_data[w->vis_data_len++] = b;
            }
            if (b != 0) continue;
            uint32_t rep = 1;
            while (j + 1 < row_bytes && row[j + 1] == 0 && rep < 255) {
                rep++;
                j++;
            }
            if (w->vis_data_len < MAX_VIS_BYTES) {
                w->vis_data[w->vis_data_len++] = static_cast<uint8_t>(rep);
            }
        }
    }
}

BspWorld* build_quake_arena_bsp() {
    BspWorld* w = static_cast<BspWorld*>(glorp_malloc(sizeof(BspWorld)));
    memset(w, 0, sizeof(BspWorld));

    w->planes = static_cast<BspPlane*>(glorp_malloc(MAX_PLANES * sizeof(BspPlane)));
    w->nodes = static_cast<BspNode*>(glorp_malloc(MAX_NODES * sizeof(BspNode)));
    w->leaves = static_cast<BspLeaf*>(glorp_malloc(MAX_LEAVES * sizeof(BspLeaf)));
    w->faces = static_cast<BspFace*>(glorp_malloc(MAX_FACES * sizeof(BspFace)));
    w->face_verts = static_cast<Vec3*>(glorp_malloc(MAX_FACE_VERTS * sizeof(Vec3)));
    w->portals = static_cast<BspPortal*>(glorp_malloc(MAX_PORTALS * sizeof(BspPortal)));
    w->leaf_portal_refs = static_cast<uint16_t*>(glorp_malloc(MAX_PORTAL_REFS * sizeof(uint16_t)));
    w->vis_data = static_cast<uint8_t*>(glorp_malloc(MAX_VIS_BYTES));

    BrushBox* brushes = static_cast<BrushBox*>(glorp_malloc(128 * sizeof(BrushBox)));
    uint32_t num_brushes = generate_arena_brushes(brushes, 128);

    build_bsp_recursive(w, brushes, num_brushes, {-34.0f, -34.0f, -2.0f}, {34.0f, 34.0f, 14.0f}, 0);
    emit_leaf_faces_and_portals(w, brushes, num_brushes);
    compute_portal_pvs(w);

    return w;
}

int32_t find_leaf(const BspWorld* world, const Vec3& pos) {
    int32_t num = 0;
    while (num >= 0) {
        const BspNode& node = world->nodes[num];
        const BspPlane& plane = world->planes[node.plane_idx];
        float d = plane_eval(plane, pos);
        num = (d >= 0.0f) ? node.children[0] : node.children[1];
    }
    return ~num;
}

uint32_t decompress_vis(const BspWorld* world, int32_t cluster, uint8_t* out_mask) {
    uint32_t row_bytes = world->vis_row_bytes;
    if (cluster < 0) {
        memset(out_mask, 0xFF, row_bytes);
        return row_bytes;
    }
    int32_t vis_ofs = -1;
    for (uint32_t i = 0; i < world->num_leaves; i++) {
        if (world->leaves[i].cluster == cluster) {
            vis_ofs = world->leaves[i].vis_offset;
            break;
        }
    }
    if (vis_ofs < 0) {
        memset(out_mask, 0xFF, row_bytes);
        return row_bytes;
    }

    const uint8_t* in = world->vis_data + vis_ofs;
    uint32_t out_i = 0;
    while (out_i < row_bytes) {
        uint8_t val = *in++;
        if (val != 0) {
            out_mask[out_i++] = val;
        } else {
            uint32_t count = *in++;
            while (count-- && out_i < row_bytes) {
                out_mask[out_i++] = 0;
            }
        }
    }
    return row_bytes;
}

bool pvs_test_cluster(const uint8_t* pvs_mask, int32_t cluster) {
    if (cluster < 0) return false;
    return (pvs_mask[cluster >> 3] & (1u << (cluster & 7))) != 0;
}

} // namespace bsp
