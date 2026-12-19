#include "svo.h"
#include <math.h>

typedef struct SvoStackFrame {
    uint32_t node_idx;
    float t_max;
    float px, py, pz;
    int idx;
} SvoStackFrame;

static inline int popcount_below(uint8_t mask, int bit) {
    uint8_t m = mask & (uint8_t)((1u << bit) - 1u);
    int c = 0;
    while (m) {
        c += (m & 1u);
        m >>= 1;
    }
    return c;
}

static inline float minf(float a, float b) { return a < b ? a : b; }
static inline float maxf(float a, float b) { return a > b ? a : b; }

static inline uint32_t pack_rgb(float r, float g, float b) {
    int ir = (int)(maxf(0.0f, minf(1.0f, r)) * 255.0f + 0.5f);
    int ig = (int)(maxf(0.0f, minf(1.0f, g)) * 255.0f + 0.5f);
    int ib = (int)(maxf(0.0f, minf(1.0f, b)) * 255.0f + 0.5f);
    return (0xFFu << 24) | ((uint32_t)ib << 16) | ((uint32_t)ig << 8) | (uint32_t)ir;
}

RayHit svo_raycast(const SvoTree *tree, float ox, float oy, float oz, float dx, float dy, float dz, float cone_k) {
    RayHit res = {false, 0.0f, 0.0f, 1.0f, 0.0f, 0u, 0u, 0u};

    int octant_mask = 0;
    if (dx < 0.0f) { octant_mask |= 1; ox = 1.0f - ox; dx = -dx; }
    if (dy < 0.0f) { octant_mask |= 2; oy = 1.0f - oy; dy = -dy; }
    if (dz < 0.0f) { octant_mask |= 4; oz = 1.0f - oz; dz = -dz; }

    if (dx < 1e-6f) dx = 1e-6f;
    if (dy < 1e-6f) dy = 1e-6f;
    if (dz < 1e-6f) dz = 1e-6f;

    float tx_coef = 1.0f / dx;
    float ty_coef = 1.0f / dy;
    float tz_coef = 1.0f / dz;
    float tx_bias = ox * tx_coef;
    float ty_bias = oy * ty_coef;
    float tz_bias = oz * tz_coef;

    float t0x = -tx_bias;
    float t0y = -ty_bias;
    float t0z = -tz_bias;
    float t1x = tx_coef - tx_bias;
    float t1y = ty_coef - ty_bias;
    float t1z = tz_coef - tz_bias;

    float t_min = maxf(maxf(t0x, t0y), maxf(t0z, 0.0f));
    float t_max = minf(minf(t1x, t1y), t1z);
    if (t_min >= t_max) return res;

    // Determine initial entry face normal for hits on root boundary
    int enter_axis = 0;
    if (t0y >= t0x && t0y >= t0z) enter_axis = 1;
    else if (t0z >= t0x && t0z >= t0y) enter_axis = 2;

    SvoStackFrame stack[SVO_DEPTH + 2];
    int depth = 0;
    uint32_t node_idx = 0u;
    float scale = 0.5f;
    float px = 0.0f, py = 0.0f, pz = 0.0f;
    int idx = 0;

    // Choose initial child octant at t_min
    float tcx = 0.5f * tx_coef - tx_bias;
    float tcy = 0.5f * ty_coef - ty_bias;
    float tcz = 0.5f * tz_coef - tz_bias;
    if (tcx < t_min) { idx |= 1; px = 0.5f; }
    if (tcy < t_min) { idx |= 2; py = 0.5f; }
    if (tcz < t_min) { idx |= 4; pz = 0.5f; }

    uint32_t steps = 0;
    while (steps < 192u) {
        steps++;
        uint64_t desc = tree->nodes[node_idx].descriptor;
        uint8_t valid_mask = (uint8_t)(desc & 0xFFu);
        uint8_t leaf_mask = (uint8_t)((desc >> 8) & 0xFFu);
        uint32_t first_child = (uint32_t)((desc >> 16) & 0xFFFFFFFFu);

        float c_t1x = (px + scale) * tx_coef - tx_bias;
        float c_t1y = (py + scale) * ty_coef - ty_bias;
        float c_t1z = (pz + scale) * tz_coef - tz_bias;
        float tc_max = minf(minf(c_t1x, c_t1y), c_t1z);
        float tv_max = minf(t_max, tc_max);

        int real_idx = idx ^ octant_mask;
        if ((valid_mask & (1u << real_idx)) && t_min <= tv_max + 1e-6f) {
            uint32_t child_node = first_child + (uint32_t)popcount_below(valid_mask, real_idx);
            if ((leaf_mask & (1u << real_idx)) || (scale <= cone_k * t_min) || depth >= SVO_DEPTH - 1) {
                res.hit = true;
                res.t = t_min;
                res.rgba = tree->nodes[child_node].lod_rgba;
                res.steps = steps;
                res.lod_level = (uint32_t)depth;

                float nx = 0.0f, ny = 0.0f, nz = 0.0f;
                if (enter_axis == 0) nx = (octant_mask & 1) ? 1.0f : -1.0f;
                else if (enter_axis == 1) ny = (octant_mask & 2) ? 1.0f : -1.0f;
                else nz = (octant_mask & 4) ? 1.0f : -1.0f;
                res.nx = nx;
                res.ny = ny;
                res.nz = nz;
                return res;
            }

            // PUSH into child
            stack[depth].node_idx = node_idx;
            stack[depth].t_max = t_max;
            stack[depth].px = px;
            stack[depth].py = py;
            stack[depth].pz = pz;
            stack[depth].idx = idx;
            depth++;

            node_idx = child_node;
            t_max = tv_max;
            scale *= 0.5f;

            float mx = (px + scale) * tx_coef - tx_bias;
            float my = (py + scale) * ty_coef - ty_bias;
            float mz = (pz + scale) * tz_coef - tz_bias;
            idx = 0;
            if (mx < t_min) { idx |= 1; px += scale; }
            if (my < t_min) { idx |= 2; py += scale; }
            if (mz < t_min) { idx |= 4; pz += scale; }
            continue;
        }

        // ADVANCE to next sibling or POP
        t_min = tc_max;
        bool step_x = (c_t1x <= tc_max + 1e-6f);
        bool step_y = (c_t1y <= tc_max + 1e-6f);
        bool step_z = (c_t1z <= tc_max + 1e-6f);

        if (c_t1x <= c_t1y && c_t1x <= c_t1z) enter_axis = 0;
        else if (c_t1y <= c_t1x && c_t1y <= c_t1z) enter_axis = 1;
        else enter_axis = 2;

        bool need_pop = (step_x && (idx & 1)) || (step_y && (idx & 2)) || (step_z && (idx & 4));
        if (!need_pop) {
            if (step_x) { idx |= 1; px += scale; }
            if (step_y) { idx |= 2; py += scale; }
            if (step_z) { idx |= 4; pz += scale; }
            continue;
        }

        while (need_pop) {
            if (depth == 0) {
                res.steps = steps;
                return res;
            }
            depth--;
            node_idx = stack[depth].node_idx;
            t_max = stack[depth].t_max;
            px = stack[depth].px;
            py = stack[depth].py;
            pz = stack[depth].pz;
            idx = stack[depth].idx;
            scale *= 2.0f;

            if (t_min >= t_max - 1e-6f) {
                continue;
            }
            float p_t1x = (px + scale) * tx_coef - tx_bias;
            float p_t1y = (py + scale) * ty_coef - ty_bias;
            float p_t1z = (pz + scale) * tz_coef - tz_bias;
            float pt_min = minf(minf(p_t1x, p_t1y), p_t1z);
            bool sx = (p_t1x <= pt_min + 1e-6f);
            bool sy = (p_t1y <= pt_min + 1e-6f);
            bool sz = (p_t1z <= pt_min + 1e-6f);
            if ((sx && (idx & 1)) || (sy && (idx & 2)) || (sz && (idx & 4))) {
                continue;
            }
            if (sx) { idx |= 1; px += scale; }
            if (sy) { idx |= 2; py += scale; }
            if (sz) { idx |= 4; pz += scale; }
            need_pop = false;
        }
    }

    res.steps = steps;
    return res;
}

void svo_render_view(const SvoTree *tree, uint32_t *fb_rgba, int w, int h, float eye_x, float eye_y, float eye_z, uint32_t *out_steps) {
    // Camera looking at (0.5, 0.35, 0.5)
    float tx = 0.5f - eye_x, ty = 0.34f - eye_y, tz = 0.5f - eye_z;
    float fl = sqrtf(tx * tx + ty * ty + tz * tz);
    float fx = tx / fl, fy = ty / fl, fz = tz / fl;

    // Right = normalize(cross(forward, up(0,1,0)))
    float rx = -fz, ry = 0.0f, rz = fx;
    float rl = sqrtf(rx * rx + rz * rz);
    rx /= rl; rz /= rl;

    // Up = cross(right, forward)
    float ux = ry * fz - rz * fy;
    float uy = rz * fx - rx * fz;
    float uz = rx * fy - ry * fx;

    float sun_x = 0.58f, sun_y = 0.72f, sun_z = 0.38f;
    float sl = sqrtf(sun_x * sun_x + sun_y * sun_y + sun_z * sun_z);
    sun_x /= sl; sun_y /= sl; sun_z /= sl;

    float cone_k = 0.011f; // Mip-LOD cone factor for distant voxel termination
    uint32_t total_steps = 0;

    for (int py = 0; py < h; py++) {
        float ndcy = 1.0f - 2.0f * (((float)py + 0.5f) / (float)h);
        for (int px = 0; px < w; px++) {
            float ndcx = 2.0f * (((float)px + 0.5f) / (float)w) - 1.0f;
            float rdx = fx + rx * (ndcx * 0.58f) + ux * (ndcy * 0.58f);
            float rdy = fy + ry * (ndcx * 0.58f) + uy * (ndcy * 0.58f);
            float rdz = fz + rz * (ndcx * 0.58f) + uz * (ndcy * 0.58f);
            float rdl = sqrtf(rdx * rdx + rdy * rdy + rdz * rdz);
            rdx /= rdl; rdy /= rdl; rdz /= rdl;

            RayHit hit = svo_raycast(tree, eye_x, eye_y, eye_z, rdx, rdy, rdz, cone_k);
            total_steps += hit.steps;

            if (!hit.hit) {
                float sky_t = 0.5f + 0.5f * rdy;
                fb_rgba[py * w + px] = pack_rgb(0.28f * (1.0f - sky_t) + 0.14f, 0.44f * sky_t + 0.22f, 0.65f * sky_t + 0.28f);
                continue;
            }

            // Secondary shadow ray from offset hit point
            float hx = eye_x + rdx * hit.t + hit.nx * 0.008f;
            float hy = eye_y + rdy * hit.t + hit.ny * 0.008f;
            float hz = eye_z + rdz * hit.t + hit.nz * 0.008f;
            RayHit sh = svo_raycast(tree, hx, hy, hz, sun_x, sun_y, sun_z, cone_k * 1.5f);
            total_steps += sh.steps;

            float ndotl = hit.nx * sun_x + hit.ny * sun_y + hit.nz * sun_z;
            if (ndotl < 0.0f) ndotl = 0.0f;
            float vis = sh.hit ? 0.25f : 1.0f;
            float ao = 1.0f - (float)hit.steps * 0.005f;
            if (ao < 0.45f) ao = 0.45f;

            float br = (float)(hit.rgba & 0xFFu) / 255.0f;
            float bg = (float)((hit.rgba >> 8) & 0xFFu) / 255.0f;
            float bb = (float)((hit.rgba >> 16) & 0xFFu) / 255.0f;
            float lit = (0.26f * ao + 0.85f * ndotl * vis);
            fb_rgba[py * w + px] = pack_rgb(br * lit, bg * lit, bb * lit);
        }
    }
    *out_steps = total_steps;
}
