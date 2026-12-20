#include "tracer.hpp"
#include "glorp_shim.h"

namespace {

static inline float safe_inv(float d) {
    if (d >= 0.0f) return d < 1e-8f ? 1e8f : 1.0f / d;
    return d > -1e-8f ? -1e8f : 1.0f / d;
}

static inline bool intersect_triangle(
    const Triangle& tri,
    const Ray& ray,
    float tmax,
    float& out_t,
    float& out_u,
    float& out_v
) {
    Vec3 pvec = cross(ray.dir, tri.e2);
    float det = dot(tri.e1, pvec);
    if (fabsf(det) < 1e-8f) return false;
    float inv_det = 1.0f / det;

    Vec3 tvec = ray.origin - tri.v0;
    float u = dot(tvec, pvec) * inv_det;
    if (u < 0.0f || u > 1.0f) return false;

    Vec3 qvec = cross(tvec, tri.e1);
    float v = dot(ray.dir, qvec) * inv_det;
    if (v < 0.0f || u + v > 1.0f) return false;

    float t = dot(tri.e2, qvec) * inv_det;
    if (t < ray.tmin || t >= tmax) return false;

    out_t = t;
    out_u = u;
    out_v = v;
    return true;
}

static inline int simd_intersect_4_boxes(
    const QBVHNode& node,
    v128_t ox4, v128_t oy4, v128_t oz4,
    v128_t ix4, v128_t iy4, v128_t iz4,
    v128_t tmin_ray4, v128_t tmax_ray4,
    float out_tmin[4]
) {
    v128_t bminx = wasm_v128_load(node.bminx);
    v128_t bmaxx = wasm_v128_load(node.bmaxx);
    v128_t t0x = wasm_f32x4_mul(wasm_f32x4_sub(bminx, ox4), ix4);
    v128_t t1x = wasm_f32x4_mul(wasm_f32x4_sub(bmaxx, ox4), ix4);
    v128_t tmin = wasm_f32x4_max(tmin_ray4, wasm_f32x4_min(t0x, t1x));
    v128_t tmax = wasm_f32x4_min(tmax_ray4, wasm_f32x4_max(t0x, t1x));

    v128_t bminy = wasm_v128_load(node.bminy);
    v128_t bmaxy = wasm_v128_load(node.bmaxy);
    v128_t t0y = wasm_f32x4_mul(wasm_f32x4_sub(bminy, oy4), iy4);
    v128_t t1y = wasm_f32x4_mul(wasm_f32x4_sub(bmaxy, oy4), iy4);
    tmin = wasm_f32x4_max(tmin, wasm_f32x4_min(t0y, t1y));
    tmax = wasm_f32x4_min(tmax, wasm_f32x4_max(t0y, t1y));

    v128_t bminz = wasm_v128_load(node.bminz);
    v128_t bmaxz = wasm_v128_load(node.bmaxz);
    v128_t t0z = wasm_f32x4_mul(wasm_f32x4_sub(bminz, oz4), iz4);
    v128_t t1z = wasm_f32x4_mul(wasm_f32x4_sub(bmaxz, oz4), iz4);
    tmin = wasm_f32x4_max(tmin, wasm_f32x4_min(t0z, t1z));
    tmax = wasm_f32x4_min(tmax, wasm_f32x4_max(t0z, t1z));

    wasm_v128_store(out_tmin, tmin);
    v128_t hit = wasm_f32x4_le(tmin, tmax);
    return wasm_i32x4_bitmask(hit) & 0xF;
}

} // namespace

HitInfo trace_qbvh_closest(const Scene& scene, const QBVH& qbvh, const Ray& ray, uint64_t& aabb_tests, uint64_t& tri_tests) {
    HitInfo best{ray.tmax, 0.0f, 0.0f, 0, false};

    v128_t ox4 = wasm_f32x4_splat(ray.origin.x);
    v128_t oy4 = wasm_f32x4_splat(ray.origin.y);
    v128_t oz4 = wasm_f32x4_splat(ray.origin.z);
    v128_t ix4 = wasm_f32x4_splat(safe_inv(ray.dir.x));
    v128_t iy4 = wasm_f32x4_splat(safe_inv(ray.dir.y));
    v128_t iz4 = wasm_f32x4_splat(safe_inv(ray.dir.z));
    v128_t tmin4 = wasm_f32x4_splat(ray.tmin);
    v128_t tmax4 = wasm_f32x4_splat(best.t);

    struct StackItem {
        int32_t node;
        float tmin;
    };
    StackItem stack[128];
    int sp = 0;
    stack[sp++] = StackItem{0, ray.tmin};

    while (sp > 0) {
        StackItem cur = stack[--sp];
        if (cur.tmin > best.t) continue;

        const QBVHNode& qn = qbvh.nodes[cur.node];
        float hit_tmin[4];
        int mask = simd_intersect_4_boxes(qn, ox4, oy4, oz4, ix4, iy4, iz4, tmin4, tmax4, hit_tmin);
        aabb_tests += 4;
        if (mask == 0) continue;

        int32_t cand_nodes[4];
        float cand_tmin[4];
        int cand_cnt = 0;

        for (int k = 0; k < 4; k++) {
            if ((mask & (1 << k)) == 0) continue;
            int32_t child = qn.children[k];
            if (child == -1) continue;
            if (child < -1) {
                uint32_t enc = (uint32_t)(-(child + 2));
                uint32_t first = enc >> 4;
                uint32_t count = (enc & 0xFu) + 1;
                for (uint32_t i = 0; i < count; i++) {
                    uint32_t tid = qbvh.tri_indices[first + i];
                    tri_tests++;
                    float t, u, v;
                    if (intersect_triangle(scene.tris[tid], ray, best.t, t, u, v)) {
                        best.t = t;
                        best.u = u;
                        best.v = v;
                        best.tri_id = tid;
                        best.hit = true;
                        tmax4 = wasm_f32x4_splat(best.t);
                    }
                }
            } else {
                cand_nodes[cand_cnt] = child;
                cand_tmin[cand_cnt] = hit_tmin[k];
                cand_cnt++;
            }
        }

        // Sort internal children descending by tmin so closest is popped first
        for (int a = 0; a < cand_cnt; a++) {
            for (int b = a + 1; b < cand_cnt; b++) {
                if (cand_tmin[b] > cand_tmin[a]) {
                    float tt = cand_tmin[a]; cand_tmin[a] = cand_tmin[b]; cand_tmin[b] = tt;
                    int32_t tn = cand_nodes[a]; cand_nodes[a] = cand_nodes[b]; cand_nodes[b] = tn;
                }
            }
        }
        for (int a = 0; a < cand_cnt; a++) {
            if (cand_tmin[a] <= best.t && sp < 128) {
                stack[sp++] = StackItem{cand_nodes[a], cand_tmin[a]};
            }
        }
    }
    return best;
}

bool trace_qbvh_occluded(const Scene& scene, const QBVH& qbvh, const Ray& ray, uint64_t& aabb_tests, uint64_t& tri_tests) {
    v128_t ox4 = wasm_f32x4_splat(ray.origin.x);
    v128_t oy4 = wasm_f32x4_splat(ray.origin.y);
    v128_t oz4 = wasm_f32x4_splat(ray.origin.z);
    v128_t ix4 = wasm_f32x4_splat(safe_inv(ray.dir.x));
    v128_t iy4 = wasm_f32x4_splat(safe_inv(ray.dir.y));
    v128_t iz4 = wasm_f32x4_splat(safe_inv(ray.dir.z));
    v128_t tmin4 = wasm_f32x4_splat(ray.tmin);
    v128_t tmax4 = wasm_f32x4_splat(ray.tmax);

    int32_t stack[128];
    int sp = 0;
    stack[sp++] = 0;

    while (sp > 0) {
        int32_t idx = stack[--sp];
        const QBVHNode& qn = qbvh.nodes[idx];
        float hit_tmin[4];
        int mask = simd_intersect_4_boxes(qn, ox4, oy4, oz4, ix4, iy4, iz4, tmin4, tmax4, hit_tmin);
        aabb_tests += 4;
        if (mask == 0) continue;

        for (int k = 0; k < 4; k++) {
            if ((mask & (1 << k)) == 0) continue;
            int32_t child = qn.children[k];
            if (child == -1) continue;
            if (child < -1) {
                uint32_t enc = (uint32_t)(-(child + 2));
                uint32_t first = enc >> 4;
                uint32_t count = (enc & 0xFu) + 1;
                for (uint32_t i = 0; i < count; i++) {
                    uint32_t tid = qbvh.tri_indices[first + i];
                    tri_tests++;
                    float t, u, v;
                    if (intersect_triangle(scene.tris[tid], ray, ray.tmax, t, u, v)) {
                        return true;
                    }
                }
            } else if (sp < 128) {
                stack[sp++] = child;
            }
        }
    }
    return false;
}

RenderResult render_qbvh_scene(const Scene& scene, const QBVH& qbvh, uint32_t width, uint32_t height) {
    uint8_t* rgb = (uint8_t*)glorp_malloc(width * height * 3);

    Vec3 cam_pos(0.2f, 1.55f, 4.9f);
    Vec3 cam_target(0.0f, 0.1f, -0.3f);
    Vec3 forward = normalize(cam_target - cam_pos);
    Vec3 right = normalize(cross(forward, Vec3(0.0f, 1.0f, 0.0f)));
    Vec3 up = cross(right, forward);
    float half_h = (float)tan(0.5 * 50.0 * M_PI / 180.0);
    float half_w = half_h * ((float)width / (float)height);

    Vec3 light_pos(2.8f, 4.4f, 3.2f);
    Vec3 light_col(14.0f, 13.0f, 11.5f);

    uint32_t primary_hits = 0;
    uint32_t shadow_hits = 0;
    uint64_t aabb_tests = 0;
    uint64_t tri_tests = 0;

    for (uint32_t py = 0; py < height; py++) {
        float ndc_y = 1.0f - 2.0f * ((float)py + 0.5f) / (float)height;
        for (uint32_t px = 0; px < width; px++) {
            float ndc_x = 2.0f * ((float)px + 0.5f) / (float)width - 1.0f;
            Vec3 dir = normalize(forward + right * (ndc_x * half_w) + up * (ndc_y * half_h));
            Ray r{cam_pos, dir, 1e-4f, 100.0f};

            HitInfo h = trace_qbvh_closest(scene, qbvh, r, aabb_tests, tri_tests);
            Vec3 col(0.0f, 0.0f, 0.0f);

            if (!h.hit) {
                float t_sky = 0.5f * (dir.y + 1.0f);
                col = Vec3(0.18f, 0.25f, 0.38f) * (1.0f - t_sky) + Vec3(0.62f, 0.78f, 0.96f) * t_sky;
            } else {
                primary_hits++;
                const Triangle& tri = scene.tris[h.tri_id];
                const Material& mat = scene.mats[tri.mat_id];
                Vec3 n = dot(tri.normal, dir) < 0.0f ? tri.normal : tri.normal * -1.0f;
                Vec3 hit_p = r.origin + r.dir * h.t;

                Vec3 to_l = light_pos - hit_p;
                float dist2 = dot(to_l, to_l);
                float dist = sqrtf(fmaxf_safe(1e-6f, dist2));
                Vec3 ldir = to_l * (1.0f / dist);

                float ndotl = fmaxf_safe(0.0f, dot(n, ldir));
                Vec3 sky_amb = Vec3(0.14f, 0.17f, 0.22f) * (0.5f + 0.5f * n.y);
                col = mat.albedo * sky_amb;

                if (ndotl > 0.0f) {
                    Ray sray{hit_p + n * 1e-3f, ldir, 1e-3f, dist - 2e-3f};
                    bool occ = trace_qbvh_occluded(scene, qbvh, sray, aabb_tests, tri_tests);
                    if (occ) {
                        shadow_hits++;
                    } else {
                        Vec3 hvec = normalize(ldir - dir);
                        float ndoth = fmaxf_safe(0.0f, dot(n, hvec));
                        float shininess = (1.0f - mat.roughness) * 96.0f + 4.0f;
                        float spec = powf(ndoth, shininess) * (0.04f + 0.65f * mat.metallic);
                        float atten = 1.0f / fmaxf_safe(0.5f, dist2);
                        Vec3 diff = mat.albedo * (1.0f - 0.5f * mat.metallic);
                        col = col + (diff + Vec3(spec, spec, spec)) * light_col * (ndotl * atten);
                    }
                }

                // Single glossy bounce on metallic surfaces
                if (mat.metallic > 0.6f) {
                    Vec3 refl_dir = dir - n * (2.0f * dot(dir, n));
                    Ray bray{hit_p + n * 1e-3f, normalize(refl_dir), 1e-3f, 50.0f};
                    HitInfo bh = trace_qbvh_closest(scene, qbvh, bray, aabb_tests, tri_tests);
                    if (bh.hit) {
                        const Triangle& btri = scene.tris[bh.tri_id];
                        const Material& bmat = scene.mats[btri.mat_id];
                        Vec3 bn = dot(btri.normal, bray.dir) < 0.0f ? btri.normal : btri.normal * -1.0f;
                        float bndotl = fmaxf_safe(0.15f, dot(bn, normalize(light_pos)));
                        col = col + mat.albedo * bmat.albedo * (0.45f * bndotl);
                    } else {
                        col = col + mat.albedo * Vec3(0.28f, 0.36f, 0.48f) * 0.45f;
                    }
                }
            }

            // ACES-like tone map + gamma
            auto tonemap = [](float v) -> uint8_t {
                float x = v / (1.0f + v);
                float g = powf(clampf(x, 0.0f, 1.0f), 1.0f / 2.2f);
                int q = (int)(g * 255.0f + 0.5f);
                return (uint8_t)(q < 0 ? 0 : (q > 255 ? 255 : q));
            };
            uint32_t off = (py * width + px) * 3;
            rgb[off + 0] = tonemap(col.x);
            rgb[off + 1] = tonemap(col.y);
            rgb[off + 2] = tonemap(col.z);
        }
    }

    return RenderResult{rgb, width, height, primary_hits, shadow_hits, aabb_tests, tri_tests};
}
