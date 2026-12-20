#include "glorp_shim.h"
#include "sdf_vm.hpp"

#include <math.h>
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

namespace {

inline v128_t splat(float v) { return wasm_f32x4_splat(v); }

inline v128_t dot3(const Vec3x4& a, const Vec3x4& b) {
    return wasm_f32x4_add(
        wasm_f32x4_add(wasm_f32x4_mul(a.x, b.x), wasm_f32x4_mul(a.y, b.y)),
        wasm_f32x4_mul(a.z, b.z));
}

inline Vec3x4 normalize3(const Vec3x4& v) {
    v128_t l2 = dot3(v, v);
    v128_t inv = wasm_f32x4_div(splat(1.0f), wasm_f32x4_sqrt(wasm_f32x4_max(l2, splat(1e-12f))));
    return Vec3x4{wasm_f32x4_mul(v.x, inv), wasm_f32x4_mul(v.y, inv), wasm_f32x4_mul(v.z, inv)};
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    SdfProgram prog = build_csg_scene();

    // Camera setup looking at origin
    const float cam_x = 3.2f, cam_y = 2.05f, cam_z = 4.1f;
    // Forward = normalize(-cam)
    float fl = sqrtf(cam_x * cam_x + cam_y * cam_y + cam_z * cam_z);
    float fx = -cam_x / fl, fy = -cam_y / fl, fz = -cam_z / fl;
    // Right = normalize(cross(forward, (0,1,0))) = normalize((-fz, 0, fx))
    float rl = sqrtf(fz * fz + fx * fx);
    float rx = -fz / rl, ry = 0.0f, rz = fx / rl;
    // Up = cross(right, forward)
    float ux = ry * fz - rz * fy;
    float uy = rz * fx - rx * fz;
    float uz = rx * fy - ry * fx;

    constexpr int W = 96;
    constexpr int H = 96;
    const float inv_w = 1.0f / static_cast<float>(W);
    const float inv_h = 1.0f / static_cast<float>(H);
    const float fov = 1.75f;
    const float pixel_radius = 1.0f / (static_cast<float>(H) * fov);

    // Normalized light direction
    const float lx = 0.57735f, ly = 0.707107f, lz = 0.408248f;
    const Vec3x4 light_dir{splat(lx), splat(ly), splat(lz)};

    uint64_t hash = glorp_fnv1a64_init();
    uint32_t total_hits = 0;
    uint32_t total_steps = 0;

    // Trace 2x2 pixel tiles as 4-ray SIMD128 packets
    for (int py = 0; py < H; py += 2) {
        float v0 = 1.0f - 2.0f * (static_cast<float>(py) + 0.5f) * inv_h;
        float v1 = 1.0f - 2.0f * (static_cast<float>(py + 1) + 0.5f) * inv_h;

        for (int px = 0; px < W; px += 2) {
            float u0 = 2.0f * (static_cast<float>(px) + 0.5f) * inv_w - 1.0f;
            float u1 = 2.0f * (static_cast<float>(px + 1) + 0.5f) * inv_w - 1.0f;

            v128_t vu = wasm_f32x4_make(u0, u1, u0, u1);
            v128_t vv = wasm_f32x4_make(v0, v0, v1, v1);

            Vec3x4 raw_dir{
                wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(splat(rx), vu), wasm_f32x4_mul(splat(ux), vv)), splat(fx * fov)),
                wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(splat(ry), vu), wasm_f32x4_mul(splat(uy), vv)), splat(fy * fov)),
                wasm_f32x4_add(wasm_f32x4_add(wasm_f32x4_mul(splat(rz), vu), wasm_f32x4_mul(splat(uz), vv)), splat(fz * fov)),
            };

            RayPacket4 pkt{
                Vec3x4{splat(cam_x), splat(cam_y), splat(cam_z)},
                normalize3(raw_dir),
            };

            TracePacketResult tr = trace_packet_enhanced(prog, pkt, 22.0f, pixel_radius);
            total_steps += tr.steps_sum;

            int mask = wasm_i32x4_bitmask(tr.hit_mask);
            total_hits += static_cast<uint32_t>(__builtin_popcount(mask));

            if (mask != 0) {
                Vec3x4 hit_p{
                    wasm_f32x4_add(pkt.orig.x, wasm_f32x4_mul(pkt.dir.x, tr.t)),
                    wasm_f32x4_add(pkt.orig.y, wasm_f32x4_mul(pkt.dir.y, tr.t)),
                    wasm_f32x4_add(pkt.orig.z, wasm_f32x4_mul(pkt.dir.z, tr.t)),
                };
                Vec3x4 n = estimate_normal4(prog, hit_p, 0.002f);

                // Offset surface point along normal for shadow & AO
                Vec3x4 sp{
                    wasm_f32x4_add(hit_p.x, wasm_f32x4_mul(n.x, splat(0.006f))),
                    wasm_f32x4_add(hit_p.y, wasm_f32x4_mul(n.y, splat(0.006f))),
                    wasm_f32x4_add(hit_p.z, wasm_f32x4_mul(n.z, splat(0.006f))),
                };

                v128_t ndl = wasm_f32x4_max(dot3(n, light_dir), splat(0.0f));
                v128_t sh = soft_shadow4(prog, sp, light_dir, 0.03f, 6.0f, 8.0f);
                v128_t ao = ambient_occlusion4(prog, hit_p, n);

                v128_t lit = wasm_f32x4_add(
                    wasm_f32x4_mul(splat(0.22f), ao),
                    wasm_f32x4_mul(ndl, sh));

                // Quantize luminance to 0..255 with saturating float-to-int
                v128_t q = wasm_i32x4_trunc_sat_f32x4(
                    wasm_f32x4_min(wasm_f32x4_max(wasm_f32x4_mul(lit, splat(255.0f)), splat(0.0f)), splat(255.0f)));

                alignas(16) int32_t lanes[4];
                wasm_v128_store(lanes, q);
                uint32_t packed = 0;
                for (int k = 0; k < 4; ++k) {
                    uint32_t lum = (mask & (1 << k)) ? static_cast<uint32_t>(lanes[k]) : 0u;
                    packed |= (lum & 0xFFu) << (k * 8);
                }
                hash = glorp_fnv1a64_u64(hash, packed);
            } else {
                hash = glorp_fnv1a64_u64(hash, 0x10101010ULL);
            }
        }
    }

    hash = glorp_fnv1a64_u64(hash, total_hits);
    hash = glorp_fnv1a64_u64(hash, total_steps);
    return hash;
}
