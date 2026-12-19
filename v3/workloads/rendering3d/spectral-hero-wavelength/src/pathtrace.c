#include "spectral.h"

static inline uint32_t pcg_next(uint64_t* state) {
    uint64_t old = *state;
    *state = old * 6364136223846793005ULL + 0x14057b7ef767814fULL;
    uint32_t xorshifted = (uint32_t)(((old >> 18u) ^ old) >> 27u);
    uint32_t rot = (uint32_t)(old >> 59u);
    return (xorshifted >> rot) | (xorshifted << ((-rot) & 31u));
}

static inline float rand_f(uint64_t* state) {
    return (float)(pcg_next(state) >> 8) * (1.0f / 16777216.0f);
}

static inline Vec3 sample_cosine_hemisphere(Vec3 n, float u1, float u2) {
    float r = sqrtf(u1);
    float phi = 6.2831853f * u2;
    float lx = r * cosf(phi);
    float ly = r * sinf(phi);
    float lz = sqrtf(1.0f - u1 > 0.0f ? 1.0f - u1 : 0.0f);

    float sign = n.z >= 0.0f ? 1.0f : -1.0f;
    float a = -1.0f / (sign + n.z);
    float b = n.x * n.y * a;
    Vec3 t = v3(1.0f + sign * n.x * n.x * a, sign * b, -sign * n.x);
    Vec3 bt = v3(b, sign + n.y * n.y * a, -n.y);
    return vnorm(vadd(vadd(vscale(t, lx), vscale(bt, ly)), vscale(n, lz)));
}

static inline Vec3 refract_vec(Vec3 dir, Vec3 n, float eta) {
    float cos_i = clampf(-vdot(dir, n), -1.0f, 1.0f);
    float k = 1.0f - eta * eta * (1.0f - cos_i * cos_i);
    if (k < 0.0f) return vsub(dir, vscale(n, 2.0f * vdot(dir, n)));
    return vnorm(vadd(vscale(dir, eta), vscale(n, eta * cos_i - sqrtf(k))));
}

static inline uint8_t to_srgb_u8(float x) {
    if (x <= 0.0f) return 0;
    float num = x * (2.51f * x + 0.03f);
    float den = x * (2.43f * x + 0.59f) + 0.14f;
    float y = clampf(num / den, 0.0f, 1.0f);
    y = sqrtf(y);
    int iv = (int)(y * 255.0f + 0.5f);
    return (uint8_t)(iv < 0 ? 0 : (iv > 255 ? 255 : iv));
}

static v128_t sample_direct_light_spectral(const SpectralScene* s, Vec3 pos, Vec3 n, v128_t lambda, uint64_t* rng) {
    float lx = s->light_min.x + rand_f(rng) * (s->light_max.x - s->light_min.x);
    float lz = s->light_min.z + rand_f(rng) * (s->light_max.z - s->light_min.z);
    Vec3 lp = v3(lx, s->light_min.y, lz);
    Vec3 to_l = vsub(lp, pos);
    float d2 = vdot(to_l, to_l);
    float dist = sqrtf(d2 + 1e-6f);
    Vec3 ldir = vscale(to_l, 1.0f / dist);

    float cos_n = vdot(n, ldir);
    float cos_l = -ldir.y;
    if (cos_n <= 1e-4f || cos_l <= 1e-4f) return wasm_f32x4_splat(0.0f);

    HitInfo sh = spectral_scene_trace(s, vadd(pos, vscale(n, 1e-3f)), ldir, dist - 0.02f);
    if (sh.hit && sh.mat != MAT_LIGHT_D65) return wasm_f32x4_splat(0.0f);

    float area = (s->light_max.x - s->light_min.x) * (s->light_max.z - s->light_min.z);
    float geom = (cos_n * cos_l * area) / (3.14159265f * (d2 + 0.05f));
    return wasm_f32x4_mul(eval_d65_illuminant(lambda), wasm_f32x4_splat(geom));
}

void render_spectral_frame(const SpectralScene* s, int w, int h, int spp, uint8_t* rgba_out, Vec3* xyz_accum_out, SpectralStats* stats) {
    Vec3 eye = v3(0.0f, 1.32f, 3.25f);
    Vec3 target = v3(0.0f, 0.92f, -1.05f);
    Vec3 forward = vnorm(vsub(target, eye));
    Vec3 right = vnorm(vcross(forward, v3(0, 1, 0)));
    Vec3 up = vnorm(vcross(right, forward));
    float aspect = (float)w / (float)h;
    float fov = 0.70f;

    uint64_t rng = 0x535045435452414CULL;
    float inv_spp = 1.0f / (float)spp;

    for (int py = 0; py < h; ++py) {
        for (int px = 0; px < w; ++px) {
            float sum_X = 0.0f, sum_Y = 0.0f, sum_Z = 0.0f;

            for (int sample = 0; sample < spp; ++sample) {
                float jx = rand_f(&rng);
                float jy = rand_f(&rng);
                float ndc_x = (2.0f * ((float)px + jx) / (float)w - 1.0f) * aspect;
                float ndc_y = 1.0f - 2.0f * ((float)py + jy) / (float)h;
                Vec3 dir = vnorm(vadd(forward, vadd(vscale(right, ndc_x * fov), vscale(up, ndc_y * fov))));
                Vec3 orig = eye;

                HeroPacket pkt = hero_packet_init(rand_f(&rng));
                stats->paths_traced++;

                for (int bounce = 0; bounce < 5; ++bounce) {
                    HitInfo hi = spectral_scene_trace(s, orig, dir, 30.0f);
                    if (!hi.hit) break;
                    stats->total_bounces++;

                    if (hi.mat == MAT_LIGHT_D65) {
                        if (bounce == 0) {
                            v128_t le = eval_d65_illuminant(pkt.lambda);
                            pkt.radiance = wasm_f32x4_relaxed_madd(pkt.throughput, le, pkt.radiance);
                        }
                        break;
                    }

                    if (hi.mat == MAT_SELLMEIER_GLASS) {
                        float lams[4];
                        wasm_v128_store(lams, pkt.lambda);
                        float ior_hero = sellmeier_ior_scalar(lams[0]);
                        bool entering = vdot(dir, hi.normal) < 0.0f;
                        Vec3 nn = entering ? hi.normal : vscale(hi.normal, -1.0f);
                        float eta_i = entering ? 1.0f : ior_hero;
                        float eta_t = entering ? ior_hero : 1.0f;

                        float fr = fresnel_dielectric(-vdot(dir, nn), eta_i, eta_t);
                        if (rand_f(&rng) < fr) {
                            dir = vnorm(vsub(dir, vscale(nn, 2.0f * vdot(dir, nn))));
                            orig = vadd(hi.pos, vscale(nn, 1e-3f));
                        } else {
                            dir = refract_vec(dir, nn, eta_i / eta_t);
                            orig = vsub(hi.pos, vscale(nn, 1e-3f));
                            // Dispersive refraction separates companion wavelengths: collapse to hero lane with 4x weight
                            if (!pkt.dispersed) {
                                float th[4];
                                wasm_v128_store(th, pkt.throughput);
                                pkt.throughput = wasm_f32x4_make(th[0] * 4.0f, 0.0f, 0.0f, 0.0f);
                                pkt.dispersed = 1;
                                stats->dispersion_bounces++;
                            }
                        }
                        continue;
                    }

                    if (hi.mat == MAT_THINFILM_METAL) {
                        Vec3 nn = vdot(dir, hi.normal) < 0.0f ? hi.normal : vscale(hi.normal, -1.0f);
                        float cos_t = clampf(-vdot(dir, nn), 0.0f, 1.0f);
                        v128_t airy = eval_airy_thinfilm(pkt.lambda, cos_t, 420.0f, 1.38f);
                        pkt.throughput = wasm_f32x4_mul(pkt.throughput, airy);
                        stats->thinfilm_bounces++;

                        // Perturbed glossy reflection
                        Vec3 refl = vsub(dir, vscale(nn, 2.0f * vdot(dir, nn)));
                        Vec3 jit = sample_cosine_hemisphere(nn, rand_f(&rng), rand_f(&rng));
                        dir = vnorm(vadd(refl, vscale(jit, 0.08f)));
                        orig = vadd(hi.pos, vscale(nn, 1e-3f));
                        continue;
                    }

                    // Diffuse & Fluorescent surfaces
                    Vec3 nn = vdot(dir, hi.normal) < 0.0f ? hi.normal : vscale(hi.normal, -1.0f);
                    v128_t refl = eval_material_reflectance(hi.mat, pkt.lambda);
                    v128_t direct = sample_direct_light_spectral(s, hi.pos, nn, pkt.lambda, &rng);

                    if (hi.mat == MAT_FLUORESCENT) {
                        v128_t stokes = eval_fluorescence_rerad(pkt.lambda, direct);
                        direct = wasm_f32x4_add(wasm_f32x4_mul(refl, direct), stokes);
                        pkt.radiance = wasm_f32x4_relaxed_madd(pkt.throughput, direct, pkt.radiance);
                        stats->fluor_shifts++;
                    } else {
                        v128_t contrib = wasm_f32x4_mul(refl, direct);
                        pkt.radiance = wasm_f32x4_relaxed_madd(pkt.throughput, contrib, pkt.radiance);
                    }

                    pkt.throughput = wasm_f32x4_mul(pkt.throughput, refl);
                    dir = sample_cosine_hemisphere(nn, rand_f(&rng), rand_f(&rng));
                    orig = vadd(hi.pos, vscale(nn, 1e-3f));
                }

                float sx, sy, sz;
                packet_to_xyz(pkt.lambda, pkt.radiance, &sx, &sy, &sz);
                sum_X += sx;
                sum_Y += sy;
                sum_Z += sz;
            }

            float X = sum_X * inv_spp;
            float Y = sum_Y * inv_spp;
            float Z = sum_Z * inv_spp;
            int idx = py * w + px;
            xyz_accum_out[idx] = v3(X, Y, Z);

            Vec3 rgb = xyz_to_linear_srgb(X, Y, Z);
            rgba_out[idx * 4 + 0] = to_srgb_u8(rgb.x);
            rgba_out[idx * 4 + 1] = to_srgb_u8(rgb.y);
            rgba_out[idx * 4 + 2] = to_srgb_u8(rgb.z);
            rgba_out[idx * 4 + 3] = 255;
        }
    }
}
