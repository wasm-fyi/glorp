#include "radiosity.hpp"

void init_hemicube_weights(RadiositySystem* sys) {
    sys->hc_weights = (float*)glorp_malloc(sizeof(float) * HC_PIXELS);
    const float inv_res = 2.0f / (float)HC_RES; // pixel width in [-1, 1]^2
    const float dA = inv_res * inv_res;
    const float inv_pi = 1.0f / (float)M_PI;

    double total_sum = 0.0;
    int idx = 0;

    // Face 0: Top face (z = +1, x in [-1,1], y in [-1,1])
    for (int py = 0; py < HC_RES; py++) {
        float y = -1.0f + ((float)py + 0.5f) * inv_res;
        for (int px = 0; px < HC_RES; px++) {
            float x = -1.0f + ((float)px + 0.5f) * inv_res;
            float r2 = x * x + y * y + 1.0f;
            float dF = (1.0f / (r2 * r2)) * inv_pi * dA;
            sys->hc_weights[idx++] = dF;
            total_sum += (double)dF;
        }
    }

    // Faces 1..4: 4 half-side faces (x = +-1 or y = +-1, u in [-1,1], z in [0, 1])
    for (int face = 0; face < 4; face++) {
        for (int pz = 0; pz < HC_HALF; pz++) {
            float z = ((float)pz + 0.5f) * inv_res; // in (0, 1)
            for (int pu = 0; pu < HC_RES; pu++) {
                float u = -1.0f + ((float)pu + 0.5f) * inv_res;
                float r2 = u * u + z * z + 1.0f;
                float dF = (z / (r2 * r2)) * inv_pi * dA;
                sys->hc_weights[idx++] = dF;
                total_sum += (double)dF;
            }
        }
    }

    // Normalize so exact integral over hemicube = 1.0
    float norm = (float)(1.0 / total_sum);
    for (int i = 0; i < HC_PIXELS; i++) {
        sys->hc_weights[i] *= norm;
    }
}

static inline float edge_fn(float ax, float ay, float bx, float by, float cx, float cy) {
    return (cx - ax) * (by - ay) - (cy - ay) * (bx - ax);
}

static void rasterize_face_tri(
    Vec3 p0, Vec3 p1, Vec3 p2,
    int face_idx, int face_w, int face_h, int pix_offset, int patch_id
) {
    // Reject triangles completely behind the face plane (z <= 1e-4)
    if (p0.z <= 1e-4f && p1.z <= 1e-4f && p2.z <= 1e-4f) return;

    // Clamp z slightly positive for near-plane straddling vertices (robust lightweight projection)
    float z0 = p0.z > 1e-3f ? p0.z : 1e-3f;
    float z1 = p1.z > 1e-3f ? p1.z : 1e-3f;
    float z2 = p2.z > 1e-3f ? p2.z : 1e-3f;

    float sx0 = (p0.x / z0 + 1.0f) * 0.5f * (float)HC_RES;
    float sx1 = (p1.x / z1 + 1.0f) * 0.5f * (float)HC_RES;
    float sx2 = (p2.x / z2 + 1.0f) * 0.5f * (float)HC_RES;

    float sy0, sy1, sy2;
    if (face_idx == 0) {
        sy0 = (p0.y / z0 + 1.0f) * 0.5f * (float)HC_RES;
        sy1 = (p1.y / z1 + 1.0f) * 0.5f * (float)HC_RES;
        sy2 = (p2.y / z2 + 1.0f) * 0.5f * (float)HC_RES;
    } else {
        // Side face vertical coordinate in [0, 1] -> [0, HC_HALF]
        sy0 = (p0.y / z0) * (float)HC_HALF;
        sy1 = (p1.y / z1) * (float)HC_HALF;
        sy2 = (p2.y / z2) * (float)HC_HALF;
    }

    float area2 = edge_fn(sx0, sy0, sx1, sy1, sx2, sy2);
    if (fabsf(area2) < 1e-5f) return;
    float inv_area2 = 1.0f / area2;

    int min_x = (int)floorf(fminf_local(sx0, fminf_local(sx1, sx2)));
    int max_x = (int)ceilf(fmaxf_local(sx0, fmaxf_local(sx1, sx2)));
    int min_y = (int)floorf(fminf_local(sy0, fminf_local(sy1, sy2)));
    int max_y = (int)ceilf(fmaxf_local(sy0, fmaxf_local(sy1, sy2)));

    if (min_x < 0) min_x = 0;
    if (min_y < 0) min_y = 0;
    if (max_x >= face_w) max_x = face_w - 1;
    if (max_y >= face_h) max_y = face_h - 1;

    float d0 = v3_len(p0);
    float d1 = v3_len(p1);
    float d2 = v3_len(p2);

    for (int py = min_y; py <= max_y; py++) {
        float cy = (float)py + 0.5f;
        for (int px = min_x; px <= max_x; px++) {
            float cx = (float)px + 0.5f;
            float w0 = edge_fn(sx1, sy1, sx2, sy2, cx, cy) * inv_area2;
            float w1 = edge_fn(sx2, sy2, sx0, sy0, cx, cy) * inv_area2;
            float w2 = edge_fn(sx0, sy0, sx1, sy1, cx, cy) * inv_area2;
            if (w0 >= -1e-4f && w1 >= -1e-4f && w2 >= -1e-4f) {
                float depth = w0 * d0 + w1 * d1 + w2 * d2;
                hc_zbuf_test_write(pix_offset + py * face_w + px, depth, patch_id);
            }
        }
    }
}

void compute_all_view_factors(RadiositySystem* sys) {
    int N = sys->num_patches;

    for (int i = 0; i < N; i++) {
        const Patch& src = sys->patches[i];
        Vec3 Nv = src.normal;
        Vec3 up = (fabsf(Nv.z) < 0.9f) ? v3(0, 0, 1) : v3(1, 0, 0);
        Vec3 Tv = v3_norm(v3_cross(up, Nv));
        Vec3 Bv = v3_cross(Nv, Tv);

        hc_zbuf_clear();

        for (int j = 0; j < N; j++) {
            if (j == i) continue;
            const Patch& dst = sys->patches[j];
            // Quick horizon backface check
            Vec3 d_c = v3_sub(dst.center, src.center);
            if (v3_dot(d_c, Nv) <= -0.8f && v3_dot(v3_sub(dst.v0, src.center), Nv) <= 0.0f &&
                v3_dot(v3_sub(dst.v1, src.center), Nv) <= 0.0f &&
                v3_dot(v3_sub(dst.v2, src.center), Nv) <= 0.0f) {
                continue;
            }

            // Transform vertices into local hemicube coordinates (u=T, v=B, w=N)
            Vec3 r0 = v3_sub(dst.v0, src.center);
            Vec3 r1 = v3_sub(dst.v1, src.center);
            Vec3 r2 = v3_sub(dst.v2, src.center);

            Vec3 q0 = v3(v3_dot(r0, Tv), v3_dot(r0, Bv), v3_dot(r0, Nv));
            Vec3 q1 = v3(v3_dot(r1, Tv), v3_dot(r1, Bv), v3_dot(r1, Nv));
            Vec3 q2 = v3(v3_dot(r2, Tv), v3_dot(r2, Bv), v3_dot(r2, Nv));

            // Face 0: Top (+N)
            rasterize_face_tri(q0, q1, q2, 0, HC_RES, HC_RES, 0, j);

            // Face 1: +T side (x->B, y->N, z->T)
            int off1 = HC_RES * HC_RES;
            rasterize_face_tri(v3(q0.y, q0.z, q0.x), v3(q1.y, q1.z, q1.x), v3(q2.y, q2.z, q2.x),
                               1, HC_RES, HC_HALF, off1, j);
            // Face 2: -T side (x->-B, y->N, z->-T)
            int off2 = off1 + HC_RES * HC_HALF;
            rasterize_face_tri(v3(-q0.y, q0.z, -q0.x), v3(-q1.y, q1.z, -q1.x), v3(-q2.y, q2.z, -q2.x),
                               2, HC_RES, HC_HALF, off2, j);
            // Face 3: +B side (x->-T, y->N, z->B)
            int off3 = off2 + HC_RES * HC_HALF;
            rasterize_face_tri(v3(-q0.x, q0.z, q0.y), v3(-q1.x, q1.z, q1.y), v3(-q2.x, q2.z, q2.y),
                               3, HC_RES, HC_HALF, off3, j);
            // Face 4: -B side (x->T, y->N, z->-B)
            int off4 = off3 + HC_RES * HC_HALF;
            rasterize_face_tri(v3(q0.x, q0.z, -q0.y), v3(q1.x, q1.z, -q1.y), v3(q2.x, q2.z, -q2.y),
                               4, HC_RES, HC_HALF, off4, j);
        }

        // Accumulate form factors F[i, j] from multi-memory z-buffer
        float* row = &sys->form_factors[i * N];
        for (int p = 0; p < HC_PIXELS; p++) {
            int pid = hc_zbuf_read_id(p);
            if (pid >= 0 && pid < N) {
                row[pid] += sys->hc_weights[p];
            }
        }

        float row_sum = 0.0f;
        for (int j = 0; j < N; j++) row_sum += row[j];
        float guarded = hc_guard_row_sum(row_sum);
        if (row_sum > 1.0f) {
            float scale = guarded / row_sum;
            for (int j = 0; j < N; j++) row[j] *= scale;
        }
    }
}
