#include "bsp_render.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace bsp {

Camera make_camera(const Vec3& pos, float yaw_rad, float pitch_rad) {
    Camera c;
    c.pos = pos;
    float cy = cosf(yaw_rad), sy = sinf(yaw_rad);
    float cp = cosf(pitch_rad), sp = sinf(pitch_rad);

    c.forward = normalize({cy * cp, sy * cp, sp});
    Vec3 world_up = {0.0f, 0.0f, 1.0f};
    c.right = normalize(cross(c.forward, world_up));
    c.up = normalize(cross(c.right, c.forward));

    c.fov_x_tan = 0.85f;
    c.fov_y_tan = 0.85f * (static_cast<float>(FB_HEIGHT) / static_cast<float>(FB_WIDTH));
    c.near_z = 0.35f;
    c.far_z = 96.0f;

    // 5 inward-pointing frustum planes
    auto set_plane = [&](int idx, const Vec3& n) {
        Vec3 nn = normalize(n);
        c.frustum[idx].normal = nn;
        c.frustum[idx].dist = dot(nn, c.pos) + (idx == 0 ? c.near_z : 0.0f);
    };
    set_plane(0, c.forward);
    set_plane(1, c.forward * c.fov_x_tan + c.right);
    set_plane(2, c.forward * c.fov_x_tan - c.right);
    set_plane(3, c.forward * c.fov_y_tan + c.up);
    set_plane(4, c.forward * c.fov_y_tan - c.up);
    return c;
}

static bool aabb_outside_frustum(const Vec3& mins, const Vec3& maxs, const FrustumPlane* planes) {
    for (int i = 0; i < 5; i++) {
        const Vec3& n = planes[i].normal;
        // Positive vertex (p-vertex) along plane normal
        Vec3 pv = {
            (n.x >= 0.0f) ? maxs.x : mins.x,
            (n.y >= 0.0f) ? maxs.y : mins.y,
            (n.z >= 0.0f) ? maxs.z : mins.z,
        };
        if (dot(n, pv) - planes[i].dist < -0.01f) {
            return true;
        }
    }
    return false;
}

struct ClipVert {
    Vec3 pos;
    float cam_x, cam_y, cam_z;
};

static uint32_t clip_poly_plane(const ClipVert* in, uint32_t count, const FrustumPlane& pl, ClipVert* out) {
    if (count < 3) return 0;
    uint32_t out_n = 0;
    for (uint32_t i = 0; i < count; i++) {
        const ClipVert& a = in[i];
        const ClipVert& b = in[(i + 1) % count];
        float da = dot(pl.normal, a.pos) - pl.dist;
        float db = dot(pl.normal, b.pos) - pl.dist;
        bool ina = (da >= -1e-4f);
        bool inb = (db >= -1e-4f);
        if (ina) {
            if (out_n < 16) out[out_n++] = a;
        }
        if (ina != inb) {
            float t = da / (da - db);
            if (t < 0.0f) t = 0.0f;
            if (t > 1.0f) t = 1.0f;
            if (out_n < 16) {
                ClipVert& v = out[out_n++];
                v.pos = a.pos + (b.pos - a.pos) * t;
                v.cam_x = a.cam_x + (b.cam_x - a.cam_x) * t;
                v.cam_y = a.cam_y + (b.cam_y - a.cam_y) * t;
                v.cam_z = a.cam_z + (b.cam_z - a.cam_z) * t;
            }
        }
    }
    return out_n;
}

struct ScreenVert {
    float sx, sy, inv_z;
};

static inline float edge_fn(float ax, float ay, float bx, float by, float cx, float cy) {
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
}

static void rasterize_triangle(
    const ScreenVert& v0,
    const ScreenVert& v1,
    const ScreenVert& v2,
    uint8_t r,
    uint8_t g,
    uint8_t b,
    Framebuffer* fb,
    RenderStats* stats
) {
    float area = edge_fn(v0.sx, v0.sy, v1.sx, v1.sy, v2.sx, v2.sy);
    if (fabsf(area) < 0.25f) return;

    // Ensure positive winding
    ScreenVert a = v0, b_v = v1, c = v2;
    if (area < 0.0f) {
        ScreenVert tmp = b_v;
        b_v = c;
        c = tmp;
        area = -area;
    }
    float inv_area = 1.0f / area;

    float minxf = a.sx < b_v.sx ? a.sx : b_v.sx;
    if (c.sx < minxf) minxf = c.sx;
    float maxxf = a.sx > b_v.sx ? a.sx : b_v.sx;
    if (c.sx > maxxf) maxxf = c.sx;
    float minyf = a.sy < b_v.sy ? a.sy : b_v.sy;
    if (c.sy < minyf) minyf = c.sy;
    float maxyf = a.sy > b_v.sy ? a.sy : b_v.sy;
    if (c.sy > maxyf) maxyf = c.sy;

    int32_t x0 = static_cast<int32_t>(floorf(minxf));
    int32_t x1 = static_cast<int32_t>(ceilf(maxxf));
    int32_t y0 = static_cast<int32_t>(floorf(minyf));
    int32_t y1 = static_cast<int32_t>(ceilf(maxyf));

    if (x0 < 0) x0 = 0;
    if (y0 < 0) y0 = 0;
    if (x1 >= static_cast<int32_t>(FB_WIDTH)) x1 = static_cast<int32_t>(FB_WIDTH) - 1;
    if (y1 >= static_cast<int32_t>(FB_HEIGHT)) y1 = static_cast<int32_t>(FB_HEIGHT) - 1;

    for (int32_t y = y0; y <= y1; y++) {
        float py = static_cast<float>(y) + 0.5f;
        for (int32_t x = x0; x <= x1; x++) {
            float px = static_cast<float>(x) + 0.5f;
            float w0 = edge_fn(b_v.sx, b_v.sy, c.sx, c.sy, px, py);
            float w1 = edge_fn(c.sx, c.sy, a.sx, a.sy, px, py);
            float w2 = edge_fn(a.sx, a.sy, b_v.sx, b_v.sy, px, py);
            if (w0 < 0.0f || w1 < 0.0f || w2 < 0.0f) continue;

            float inv_z = (w0 * a.inv_z + w1 * b_v.inv_z + w2 * c.inv_z) * inv_area;
            uint32_t idx = static_cast<uint32_t>(y) * FB_WIDTH + static_cast<uint32_t>(x);
            if (inv_z > fb->zbuf[idx]) {
                fb->zbuf[idx] = inv_z;
                float dist = 1.0f / (inv_z + 1e-6f);
                float fog = 1.0f - dist * 0.012f;
                if (fog < 0.2f) fog = 0.2f;
                if (fog > 1.0f) fog = 1.0f;
                fb->rgb[idx * 3 + 0] = static_cast<uint8_t>(static_cast<float>(r) * fog);
                fb->rgb[idx * 3 + 1] = static_cast<uint8_t>(static_cast<float>(g) * fog);
                fb->rgb[idx * 3 + 2] = static_cast<uint8_t>(static_cast<float>(b) * fog);
                stats->pixels_drawn++;
            } else {
                stats->pixels_z_rejected++;
            }
        }
    }
}

static void draw_face(const BspWorld* world, const BspFace& face, const Camera& cam, Framebuffer* fb, RenderStats* stats) {
    // Backface cull against face normal
    const Vec3& v_ref = world->face_verts[face.first_vert];
    if (dot(face.normal, cam.pos - v_ref) <= 0.0f) return;

    ClipVert buf_a[16];
    ClipVert buf_b[16];
    uint32_t count = face.num_verts;
    if (count > 16) count = 16;

    for (uint32_t i = 0; i < count; i++) {
        const Vec3& p = world->face_verts[face.first_vert + i];
        Vec3 rel = p - cam.pos;
        buf_a[i] = {p, dot(rel, cam.right), dot(rel, cam.up), dot(rel, cam.forward)};
    }

    ClipVert* cur = buf_a;
    ClipVert* nxt = buf_b;
    for (int p = 0; p < 5; p++) {
        count = clip_poly_plane(cur, count, cam.frustum[p], nxt);
        if (count < 3) return;
        ClipVert* tmp = cur;
        cur = nxt;
        nxt = tmp;
    }

    stats->faces_submitted++;

    // Material palette + directional lambert shading
    static constexpr uint8_t MAT_PAL[9][3] = {
        {160, 160, 160}, {110, 102, 92}, {90, 96, 112},
        {150, 128, 104}, {178, 146, 112}, {132, 118, 96},
        {126, 148, 134}, {184, 122, 92}, {108, 138, 176},
    };
    uint8_t mid = face.material_id < 9 ? face.material_id : 0;
    Vec3 sun_dir = normalize({0.45f, 0.35f, 0.82f});
    float ndotl = dot(face.normal, sun_dir);
    float shade = 0.45f + 0.55f * (ndotl > 0.0f ? ndotl : 0.0f);
    float lm = static_cast<float>(face.light_base) / 210.0f;
    float gain = shade * lm;
    if (gain > 1.15f) gain = 1.15f;

    auto scale_c = [&](uint8_t c) -> uint8_t {
        float v = static_cast<float>(c) * gain;
        if (v > 255.0f) v = 255.0f;
        return static_cast<uint8_t>(v);
    };
    uint8_t cr = scale_c(MAT_PAL[mid][0]);
    uint8_t cg = scale_c(MAT_PAL[mid][1]);
    uint8_t cb = scale_c(MAT_PAL[mid][2]);

    ScreenVert sv[16];
    float half_w = 0.5f * static_cast<float>(FB_WIDTH);
    float half_h = 0.5f * static_cast<float>(FB_HEIGHT);
    for (uint32_t i = 0; i < count; i++) {
        float z = cur[i].cam_z;
        if (z < 0.1f) z = 0.1f;
        float inv_z = 1.0f / z;
        float ndc_x = (cur[i].cam_x * inv_z) / cam.fov_x_tan;
        float ndc_y = (cur[i].cam_y * inv_z) / cam.fov_y_tan;
        sv[i].sx = (ndc_x + 1.0f) * half_w;
        sv[i].sy = (1.0f - ndc_y) * half_h;
        sv[i].inv_z = inv_z;
    }

    for (uint32_t i = 1; i + 1 < count; i++) {
        rasterize_triangle(sv[0], sv[i], sv[i + 1], cr, cg, cb, fb, stats);
    }
}

struct WalkCtx {
    const BspWorld* world;
    const Camera* cam;
    const uint8_t* pvs_mask;
    Framebuffer* fb;
    RenderStats* stats;
};

static void recursive_world_node(WalkCtx& ctx, int32_t node_idx) {
    if (node_idx < 0) {
        int32_t leaf_idx = ~node_idx;
        const BspLeaf& leaf = ctx.world->leaves[leaf_idx];
        ctx.stats->leaves_tested++;
        if (leaf.contents == CONTENTS_SOLID || leaf.cluster < 0) return;

        if (!pvs_test_cluster(ctx.pvs_mask, leaf.cluster)) {
            ctx.stats->leaves_pvs_culled++;
            return;
        }
        if (aabb_outside_frustum(leaf.mins, leaf.maxs, ctx.cam->frustum)) {
            return;
        }

        ctx.stats->leaves_rendered++;
        ctx.stats->leaf_order_hash = glorp_fnv1a64_u64(ctx.stats->leaf_order_hash, static_cast<uint64_t>(leaf_idx + 1));

        for (uint16_t f = 0; f < leaf.num_faces; f++) {
            draw_face(ctx.world, ctx.world->faces[leaf.first_face + f], *ctx.cam, ctx.fb, ctx.stats);
        }
        return;
    }

    const BspNode& node = ctx.world->nodes[node_idx];
    ctx.stats->nodes_visited++;
    if (aabb_outside_frustum(node.mins, node.maxs, ctx.cam->frustum)) {
        ctx.stats->nodes_frustum_culled++;
        return;
    }

    const BspPlane& plane = ctx.world->planes[node.plane_idx];
    float d = plane_eval(plane, ctx.cam->pos);
    // Front-to-back Quake traversal: visit near side first, then far side
    int32_t near_side = (d >= 0.0f) ? 0 : 1;
    recursive_world_node(ctx, node.children[near_side]);
    recursive_world_node(ctx, node.children[near_side ^ 1]);
}

void render_bsp_frame(const BspWorld* world, const Camera& cam, Framebuffer* fb, RenderStats* stats) {
    memset(fb->rgb, 18, sizeof(fb->rgb));
    for (uint32_t i = 0; i < FB_WIDTH * FB_HEIGHT; i++) {
        fb->zbuf[i] = 0.0f;
    }
    memset(stats, 0, sizeof(RenderStats));
    stats->leaf_order_hash = glorp_fnv1a64_init();

    int32_t cam_leaf = find_leaf(world, cam.pos);
    int32_t cam_cluster = (cam_leaf >= 0 && static_cast<uint32_t>(cam_leaf) < world->num_leaves)
                              ? world->leaves[cam_leaf].cluster
                              : -1;

    uint8_t pvs_mask[128];
    decompress_vis(world, cam_cluster, pvs_mask);

    WalkCtx ctx{world, &cam, pvs_mask, fb, stats};
    recursive_world_node(ctx, 0);
}

} // namespace bsp
