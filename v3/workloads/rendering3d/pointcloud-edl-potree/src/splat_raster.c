#include "potree.h"

Mat4 mat4_mul(Mat4 a, Mat4 b) {
    Mat4 out;
    for (int r = 0; r < 4; ++r) {
        for (int c = 0; c < 4; ++c) {
            float sum = 0.0f;
            for (int k = 0; k < 4; ++k) {
                sum += a.m[r * 4 + k] * b.m[k * 4 + c];
            }
            out.m[r * 4 + c] = sum;
        }
    }
    return out;
}

Mat4 mat4_look_at(Vec3 eye, Vec3 target, Vec3 up_in) {
    Vec3 f = vnorm(vsub(target, eye));
    Vec3 s = vnorm(vcross(f, up_in));
    Vec3 u = vcross(s, f);
    Mat4 m = {{
        s.x,  s.y,  s.z,  -vdot(s, eye),
        u.x,  u.y,  u.z,  -vdot(u, eye),
       -f.x, -f.y, -f.z,   vdot(f, eye),
        0.0f, 0.0f, 0.0f,  1.0f
    }};
    return m;
}

Mat4 mat4_perspective(float fovy_rad, float aspect, float znear, float zfar) {
    float f = 1.0f / (float)tan((double)(fovy_rad * 0.5f));
    float nf = 1.0f / (znear - zfar);
    Mat4 m = {{
        f / aspect, 0.0f, 0.0f, 0.0f,
        0.0f,       f,    0.0f, 0.0f,
        0.0f,       0.0f, zfar * nf, znear * zfar * nf,
        0.0f,       0.0f, -1.0f, 0.0f
    }};
    return m;
}

Frustum frustum_from_vp(Mat4 vp) {
    Frustum fr;
    // Row vectors of VP: r0..r3
    for (int i = 0; i < 4; ++i) {
        fr.planes[0][i] = vp.m[12 + i] + vp.m[0 + i]; // Left
        fr.planes[1][i] = vp.m[12 + i] - vp.m[0 + i]; // Right
        fr.planes[2][i] = vp.m[12 + i] + vp.m[4 + i]; // Bottom
        fr.planes[3][i] = vp.m[12 + i] - vp.m[4 + i]; // Top
        fr.planes[4][i] = vp.m[12 + i] + vp.m[8 + i]; // Near
        fr.planes[5][i] = vp.m[12 + i] - vp.m[8 + i]; // Far
    }
    for (int p = 0; p < 6; ++p) {
        float l = sqrtf(fr.planes[p][0] * fr.planes[p][0] + fr.planes[p][1] * fr.planes[p][1] + fr.planes[p][2] * fr.planes[p][2]);
        float inv = l > 1e-8f ? 1.0f / l : 1.0f;
        for (int i = 0; i < 4; ++i) fr.planes[p][i] *= inv;
    }
    return fr;
}

static inline bool aabb_in_frustum_relaxed(const Frustum* fr, Vec3 bmin, Vec3 bmax) {
    v128_t vmin = wasm_f32x4_make(bmin.x, bmin.y, bmin.z, 1.0f);
    v128_t vmax = wasm_f32x4_make(bmax.x, bmax.y, bmax.z, 1.0f);

    for (int p = 0; p < 6; ++p) {
        v128_t pl = wasm_v128_load(fr->planes[p]);
        // Positive vertex per plane normal sign
        v128_t mask = wasm_f32x4_gt(pl, wasm_f32x4_splat(0.0f));
        v128_t pv = wasm_i8x16_relaxed_laneselect(vmax, vmin, mask);
        v128_t prod = wasm_f32x4_mul(pl, pv);
        float arr[4];
        wasm_v128_store(arr, prod);
        float d = arr[0] + arr[1] + arr[2] + arr[3];
        if (UNLIKELY(d < 0.0f)) return false;
    }
    return true;
}

void potree_render_lod_splats(
    const PotreeCloud* cloud,
    Mat4 vp,
    Vec3 eye,
    int w, int h,
    float* depth_buf,
    uint8_t* rgb_buf,
    PotreeStats* stats
) {
    for (int i = 0; i < w * h; ++i) {
        depth_buf[i] = 1e6f;
        rgb_buf[i * 3 + 0] = 0;
        rgb_buf[i * 3 + 1] = 0;
        rgb_buf[i * 3 + 2] = 0;
    }
    if (cloud->root_idx < 0) return;

    Frustum fr = frustum_from_vp(vp);
    float fw = (float)w;
    float fh = (float)h;
    float focal = fh * 0.95f;

    int32_t stack[512];
    int sp = 0;
    stack[sp++] = cloud->root_idx;

    const v128_t r0 = wasm_v128_load(&vp.m[0]);
    const v128_t r1 = wasm_v128_load(&vp.m[4]);
    const v128_t r2 = wasm_v128_load(&vp.m[8]);
    const v128_t r3 = wasm_v128_load(&vp.m[12]);

    while (sp > 0) {
        int32_t nid = stack[--sp];
        const OctreeNode* node = &cloud->nodes[nid];
        stats->nodes_visited++;

        if (UNLIKELY(!aabb_in_frustum_relaxed(&fr, node->bmin, node->bmax))) {
            stats->nodes_frustum_culled++;
            continue;
        }

        // Screen-space projected spacing LOD test
        Vec3 center = vscale(vadd(node->bmin, node->bmax), 0.5f);
        Vec3 half = vscale(vsub(node->bmax, node->bmin), 0.5f);
        float radius = sqrtf(vdot(half, half));
        float dist_raw = sqrtf(vdot(vsub(center, eye), vsub(center, eye))) - radius;
        float dist = dist_raw > 0.5f ? dist_raw : 0.5f;
        float proj_spacing = (node->spacing * focal) / dist;

        int splat_rad = (proj_spacing > 2.2f) ? 1 : 0;

        // Splat points belonging to this LOD node
        const LidarPoint* pts = &cloud->lod_points[node->point_start];
        for (uint32_t i = 0; i < node->point_count; ++i) {
            LidarPoint pt = pts[i];
            v128_t vp_pos = wasm_f32x4_make(pt.x, pt.y, pt.z, 1.0f);

            // Dot with VP rows via relaxed-SIMD
            float cx, cy, cz, cw;
            {
                v128_t m0 = wasm_f32x4_mul(r0, vp_pos);
                v128_t m1 = wasm_f32x4_mul(r1, vp_pos);
                v128_t m2 = wasm_f32x4_mul(r2, vp_pos);
                v128_t m3 = wasm_f32x4_mul(r3, vp_pos);
                float a0[4], a1[4], a2[4], a3[4];
                wasm_v128_store(a0, m0);
                wasm_v128_store(a1, m1);
                wasm_v128_store(a2, m2);
                wasm_v128_store(a3, m3);
                cx = a0[0] + a0[1] + a0[2] + a0[3];
                cy = a1[0] + a1[1] + a1[2] + a1[3];
                cz = a2[0] + a2[1] + a2[2] + a2[3];
                cw = a3[0] + a3[1] + a3[2] + a3[3];
            }

            if (UNLIKELY(cw <= 0.2f)) continue;
            float inv_w = 1.0f / cw;
            float sx = (cx * inv_w + 1.0f) * 0.5f * fw;
            float sy = (1.0f - cy * inv_w) * 0.5f * fh;
            float sz = cz * inv_w;
            if (sz < 0.0f || sz > 1.0f) continue;

            int px = (int)sx;
            int py = (int)sy;
            if (px < 0 || px >= w || py < 0 || py >= h) continue;

            stats->points_splatted++;

            for (int dy = -splat_rad; dy <= splat_rad; ++dy) {
                int yy = py + dy;
                if (yy < 0 || yy >= h) continue;
                for (int dx = -splat_rad; dx <= splat_rad; ++dx) {
                    int xx = px + dx;
                    if (xx < 0 || xx >= w) continue;
                    int pidx = yy * w + xx;
                    if (cw < depth_buf[pidx]) {
                        depth_buf[pidx] = cw;
                        rgb_buf[pidx * 3 + 0] = pt.r;
                        rgb_buf[pidx * 3 + 1] = pt.g;
                        rgb_buf[pidx * 3 + 2] = pt.b;
                    }
                }
            }
        }

        // Descend to children only if projected spacing still exceeds 0.85 pixels
        if (!node->is_leaf) {
            if (proj_spacing < 0.85f) {
                stats->nodes_lod_pruned++;
            } else {
                for (int c = 0; c < 8; ++c) {
                    if (node->children[c] >= 0 && sp < 512) {
                        stack[sp++] = node->children[c];
                    }
                }
            }
        }
    }
}
