#include "pssmlt.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace mlt {

static constexpr uint32_t kMaxPrimaryDims = 32;
static constexpr uint32_t kNumChains = 16;
static constexpr uint32_t kBootstrapSamples = 3072;
static constexpr uint32_t kMutationsPerChain = 1024;

struct PrimarySample {
    float value;
    uint32_t modify_time;
    float backup_value;
    uint32_t backup_modify;
};

// Kelemen (2002) symmetric primary sample space mutation
static inline float kelemen_mutate(float value, float u1, float u2) {
    const float s1 = 1.0f / 1024.0f;
    const float s2 = 1.0f / 64.0f;
    const float log_ratio = -logf(s2 / s1);
    float dv = s2 * expf(log_ratio * u1);
    if (u2 < 0.5f) {
        value += dv;
        if (value >= 1.0f) value -= 1.0f;
    } else {
        value -= dv;
        if (value < 0.0f) value += 1.0f;
    }
    return value;
}

class PSSMLTSampler {
public:
    PrimarySample samples[kMaxPrimaryDims];
    uint32_t backup_stack[kMaxPrimaryDims];
    uint32_t backup_count;
    uint32_t dim_cursor;
    uint32_t global_time;
    uint32_t large_step_time;
    bool large_step;
    Rng rng;

    void init(uint64_t seed) {
        rng = Rng(seed);
        global_time = 0;
        large_step_time = 0;
        large_step = true;
        backup_count = 0;
        dim_cursor = 0;
        for (uint32_t i = 0; i < kMaxPrimaryDims; ++i) {
            samples[i].value = rng.next_f32();
            samples[i].modify_time = 0;
            samples[i].backup_value = samples[i].value;
            samples[i].backup_modify = 0;
        }
    }

    inline void start_iteration(bool is_large) {
        global_time++;
        large_step = is_large;
        dim_cursor = 0;
        backup_count = 0;
    }

    inline float next_sample() {
        uint32_t idx = (dim_cursor < kMaxPrimaryDims) ? dim_cursor++ : (kMaxPrimaryDims - 1);
        PrimarySample& x = samples[idx];

        if (x.modify_time < global_time) {
            if (large_step) {
                x.backup_value = x.value;
                x.backup_modify = x.modify_time;
                x.modify_time = global_time;
                x.value = rng.next_f32();
            } else {
                if (x.modify_time < large_step_time) {
                    x.value = rng.next_f32();
                    x.modify_time = large_step_time;
                }
                while (x.modify_time < global_time - 1) {
                    x.value = kelemen_mutate(x.value, rng.next_f32(), rng.next_f32());
                    x.modify_time++;
                }
                x.backup_value = x.value;
                x.backup_modify = x.modify_time;
                x.modify_time = global_time;
                x.value = kelemen_mutate(x.value, rng.next_f32(), rng.next_f32());
            }
            if (backup_count < kMaxPrimaryDims) {
                backup_stack[backup_count++] = idx;
            }
        }
        return x.value;
    }

    inline void accept() {
        if (large_step) {
            large_step_time = global_time;
        }
    }

    inline void reject() {
        for (uint32_t i = 0; i < backup_count; ++i) {
            uint32_t idx = backup_stack[i];
            samples[idx].value = samples[idx].backup_value;
            samples[idx].modify_time = samples[idx].backup_modify;
        }
        global_time--;
    }
};

struct PathSample {
    Vec3 radiance;
    float px_u;
    float px_v;
    uint32_t bounces;
    bool passed_keyhole;
    bool hit_caustic;
};

static inline float fresnel_dielectric(float cos_i, float eta_i, float eta_t, float* cos_t_out) {
    float eta = eta_i / eta_t;
    float sin2_t = eta * eta * maxf(0.0f, 1.0f - cos_i * cos_i);
    if (sin2_t >= 1.0f) {
        *cos_t_out = 0.0f;
        return 1.0f;
    }
    float cos_t = sqrtf(maxf(0.0f, 1.0f - sin2_t));
    *cos_t_out = cos_t;
    float r_par = (eta_t * cos_i - eta_i * cos_t) / maxf(eta_t * cos_i + eta_i * cos_t, 1e-6f);
    float r_perp = (eta_i * cos_i - eta_t * cos_t) / maxf(eta_i * cos_i + eta_t * cos_t, 1e-6f);
    return clampf(0.5f * (r_par * r_par + r_perp * r_perp), 0.0f, 1.0f);
}

static inline Vec3 cosine_hemisphere(const Vec3& n, float u1, float u2) {
    float r = sqrtf(clampf(u1, 0.0f, 1.0f));
    float phi = 2.0f * kPi * u2;
    float x = r * cosf(phi);
    float y = r * sinf(phi);
    float z = sqrtf(maxf(0.0f, 1.0f - u1));
    return ONB::from_normal(n).to_world(Vec3(x, y, z)).normalized();
}

static PathSample evaluate_path(const Scene& scene, PSSMLTSampler& sampler, uint32_t width, uint32_t height) {
    PathSample out{};
    out.px_u = sampler.next_sample();
    out.px_v = sampler.next_sample();

    float aspect = (float)width / (float)height;
    float sx = (out.px_u * 2.0f - 1.0f) * aspect * 0.56f;
    float sy = (1.0f - out.px_v * 2.0f) * 0.56f;

    Vec3 cam_pos(0.0f, 1.38f, 2.35f);
    Vec3 cam_target(0.0f, 1.05f, -0.55f);
    Vec3 fwd = (cam_target - cam_pos).normalized();
    Vec3 right = fwd.cross(Vec3(0.0f, 1.0f, 0.0f)).normalized();
    Vec3 up = right.cross(fwd).normalized();

    Ray ray = Ray::make(cam_pos, fwd + right * sx + up * sy);
    Vec3 beta = Vec3::splat(1.0f);
    Vec3 accum(0.0f, 0.0f, 0.0f);
    bool specular_bounce = false;
    bool had_refractive = false;

    for (uint32_t bounce = 0; bounce < 7; ++bounce) {
        HitInfo hit = intersect_scene(scene, ray);
        if (!hit.hit) break;

        out.bounces++;
        if (hit.pos.z < -1.55f) out.passed_keyhole = true;

        const Material& mat = scene.mats[hit.mat_id];
        if (mat.type == MatType::Emissive) {
            if (bounce == 0 || specular_bounce) {
                accum = accum + beta * mat.emission;
                if (had_refractive && hit.mat_id == scene.light_mat_id) {
                    out.hit_caustic = true;
                }
            }
            break;
        }

        Vec3 wo = -ray.dir;
        bool entering = wo.dot(hit.normal) > 0.0f;
        Vec3 n = entering ? hit.normal : -hit.normal;

        if (mat.type == MatType::Diffuse) {
            // Next-Event Estimation toward primary hidden keyhole light
            float lu1 = sampler.next_sample();
            float lu2 = sampler.next_sample();
            Vec3 ln;
            float l_area = 1.0f;
            Vec3 l_pos = sample_light_point(scene, lu1, lu2, &ln, &l_area);
            Vec3 to_l = l_pos - hit.pos;
            float d2 = to_l.dot(to_l);
            float d = sqrtf(maxf(d2, 1e-8f));
            Vec3 l_dir = to_l * (1.0f / d);

            float ndl = n.dot(l_dir);
            float l_cos = (-l_dir).dot(ln);
            if (ndl > 0.0f && l_cos > 0.0f && !occluded(scene, hit.pos, l_dir, d)) {
                float geom = (ndl * l_cos * l_area) / maxf(d2, 1e-4f);
                Vec3 f = mat.albedo * kInvPi;
                accum = accum + beta * f * scene.mats[scene.light_mat_id].emission * geom;
                if (had_refractive) out.hit_caustic = true;
                if (hit.pos.z > -1.40f) out.passed_keyhole = true;
            }

            // Continue diffuse random walk
            float u1 = sampler.next_sample();
            float u2 = sampler.next_sample();
            Vec3 next_dir = cosine_hemisphere(n, u1, u2);
            beta = beta * mat.albedo;
            ray = Ray::make(hit.pos + n * 1e-3f, next_dir);
            specular_bounce = false;
        } else if (mat.type == MatType::Conductor) {
            float u1 = sampler.next_sample();
            float u2 = sampler.next_sample();
            Vec3 refl = ray.dir - n * (2.0f * ray.dir.dot(n));
            if (mat.roughness > 0.001f) {
                Vec3 jit = cosine_hemisphere(refl.normalized(), u1, u2);
                refl = (refl.normalized() + jit * mat.roughness).normalized();
            }
            beta = beta * mat.albedo;
            ray = Ray::make(hit.pos + n * 1e-3f, refl);
            specular_bounce = true;
        } else if (mat.type == MatType::Dielectric) {
            float eta_i = entering ? 1.0f : mat.ior;
            float eta_t = entering ? mat.ior : 1.0f;
            float cos_i = clampf(wo.dot(n), 0.0f, 1.0f);
            float cos_t = 0.0f;
            float f = fresnel_dielectric(cos_i, eta_i, eta_t, &cos_t);
            float u = sampler.next_sample();
            if (u < f) {
                Vec3 refl = ray.dir - n * (2.0f * ray.dir.dot(n));
                ray = Ray::make(hit.pos + n * 1e-3f, refl);
            } else {
                float eta = eta_i / eta_t;
                Vec3 refr = (n * (eta * cos_i - cos_t) - wo * eta).normalized();
                ray = Ray::make(hit.pos - n * 1e-3f, refr);
                beta = beta * mat.albedo;
                had_refractive = true;
            }
            specular_bounce = true;
        }

        // Russian roulette after bounce 3
        if (bounce >= 3) {
            float q = clampf(beta.max_comp(), 0.05f, 0.95f);
            float rr = sampler.next_sample();
            if (rr > q) break;
            beta = beta * (1.0f / q);
        }
    }

    out.radiance = accum;
    return out;
}

struct ChainState {
    const Scene* scene;
    PSSMLTSampler sampler;
    PathSample current;
    float current_lum;
    float b;
    float* hdr_rgb;
    uint32_t width;
    uint32_t height;
    MLTStats* stats;
};

static inline void splat_pixel(float* hdr, uint32_t w, uint32_t h, float u, float v, const Vec3& col) {
    int32_t px = (int32_t)(clampf(u, 0.0f, 0.9999f) * (float)w);
    int32_t py = (int32_t)(clampf(v, 0.0f, 0.9999f) * (float)h);
    uint32_t idx = ((uint32_t)py * w + (uint32_t)px) * 3;
    hdr[idx + 0] += col.x;
    hdr[idx + 1] += col.y;
    hdr[idx + 2] += col.z;
}

// Tail-recursive Metropolis-Hastings Markov chain step using Wasm 3.0 tail-call
static void run_chain_tail(ChainState* cs, uint32_t iter, uint32_t max_iters) {
    if (iter >= max_iters) return;

    bool is_large = (cs->sampler.rng.next_f32() < 0.25f);
    cs->sampler.start_iteration(is_large);
    if (is_large) cs->stats->large_steps++;
    else cs->stats->small_steps++;
    cs->stats->total_mutations++;

    PathSample prop = evaluate_path(*cs->scene, cs->sampler, cs->width, cs->height);
    cs->stats->total_bounces += prop.bounces;
    if (prop.passed_keyhole) cs->stats->keyhole_transits++;
    if (prop.hit_caustic) cs->stats->caustic_paths++;

    float prop_lum = prop.radiance.luminance();
    float accept_prob = (cs->current_lum > 1e-8f)
        ? clampf(prop_lum / cs->current_lum, 0.0f, 1.0f)
        : (prop_lum > 0.0f ? 1.0f : 0.0f);

    // Splat both current and proposed states weighted by acceptance probability
    if (cs->current_lum > 1e-8f) {
        float w_curr = (1.0f - accept_prob) * (cs->b / cs->current_lum);
        splat_pixel(cs->hdr_rgb, cs->width, cs->height, cs->current.px_u, cs->current.px_v, cs->current.radiance * w_curr);
    }
    if (prop_lum > 1e-8f) {
        float w_prop = accept_prob * (cs->b / prop_lum);
        splat_pixel(cs->hdr_rgb, cs->width, cs->height, prop.px_u, prop.px_v, prop.radiance * w_prop);
    }

    if (cs->sampler.rng.next_f32() < accept_prob) {
        cs->sampler.accept();
        cs->current = prop;
        cs->current_lum = prop_lum;
        if (is_large) cs->stats->accepted_large++;
        else cs->stats->accepted_small++;
    } else {
        cs->sampler.reject();
    }

    [[clang::musttail]] return run_chain_tail(cs, iter + 1, max_iters);
}

RenderResult run_pssmlt(const Scene& scene, uint32_t width, uint32_t height) {
    MLTStats stats{};
    uint32_t npix = width * height;
    float* hdr_rgb = (float*)glorp_calloc(npix * 3, sizeof(float));

    // Phase 1: Bootstrap pass to estimate normalization integral b = E[I(X)]
    float* boot_cdf = (float*)glorp_malloc((kBootstrapSamples + 1) * sizeof(float));
    uint64_t* boot_seeds = (uint64_t*)glorp_malloc(kBootstrapSamples * sizeof(uint64_t));
    boot_cdf[0] = 0.0f;

    PSSMLTSampler boot_sampler;
    float sum_lum = 0.0f;
    for (uint32_t i = 0; i < kBootstrapSamples; ++i) {
        uint64_t seed = 0x517CC1B727220A95ULL ^ ((uint64_t)i * 0x9E3779B97F4A7C15ULL);
        boot_seeds[i] = seed;
        boot_sampler.init(seed);
        boot_sampler.start_iteration(true);
        PathSample ps = evaluate_path(scene, boot_sampler, width, height);
        float lum = ps.radiance.luminance();
        sum_lum += lum;
        boot_cdf[i + 1] = sum_lum;

        // Also contribute bootstrap direct samples with low weight
        splat_pixel(hdr_rgb, width, height, ps.px_u, ps.px_v, ps.radiance * 0.25f);
    }

    float b = sum_lum / (float)kBootstrapSamples;
    stats.bootstrap_b = b;

    // Normalize CDF
    if (sum_lum > 1e-8f) {
        for (uint32_t i = 1; i <= kBootstrapSamples; ++i) {
            boot_cdf[i] /= sum_lum;
        }
    }

    // Phase 2: Spawn Markov chains importance-sampled from bootstrap CDF
    Rng chain_rng(0xDEADBEEF4242ULL);
    ChainState* cs = (ChainState*)glorp_malloc(sizeof(ChainState));
    cs->scene = &scene;
    cs->b = b;
    cs->hdr_rgb = hdr_rgb;
    cs->width = width;
    cs->height = height;
    cs->stats = &stats;

    for (uint32_t c = 0; c < kNumChains; ++c) {
        float u = chain_rng.next_f32();
        uint32_t lo = 0, hi = kBootstrapSamples - 1;
        while (lo < hi) {
            uint32_t mid = (lo + hi) >> 1;
            if (boot_cdf[mid + 1] < u) lo = mid + 1;
            else hi = mid;
        }
        cs->sampler.init(boot_seeds[lo]);
        cs->sampler.start_iteration(true);
        cs->current = evaluate_path(scene, cs->sampler, width, height);
        cs->current_lum = cs->current.radiance.luminance();
        cs->sampler.accept();

        run_chain_tail(cs, 0, kMutationsPerChain);
    }

    // Phase 3: Normalize & ACES filmic tone-map HDR splat buffer into RGBA8
    uint8_t* rgba = (uint8_t*)glorp_malloc(npix * 4);
    float total_mutations = (float)(kNumChains * kMutationsPerChain);
    float inv_spp = (float)npix / maxf(total_mutations, 1.0f);

    for (uint32_t i = 0; i < npix; ++i) {
        float r = hdr_rgb[i * 3 + 0] * inv_spp * 1.4f;
        float g = hdr_rgb[i * 3 + 1] * inv_spp * 1.4f;
        float bl = hdr_rgb[i * 3 + 2] * inv_spp * 1.4f;

        auto aces = [](float x) {
            float y = (x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f);
            y = clampf(y, 0.0f, 1.0f);
            return powf(y, 1.0f / 2.2f);
        };
        rgba[i * 4 + 0] = (uint8_t)(aces(r) * 255.0f + 0.5f);
        rgba[i * 4 + 1] = (uint8_t)(aces(g) * 255.0f + 0.5f);
        rgba[i * 4 + 2] = (uint8_t)(aces(bl) * 255.0f + 0.5f);
        rgba[i * 4 + 3] = 255;
    }

    return {rgba, width, height, stats};
}

} // namespace mlt
