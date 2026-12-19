#include "bsdf.h"

bool bsdf_is_delta(const Material *m) {
    return m->kind == MAT_DIELECTRIC;
}

static inline float fresnel_dielectric(float cos_i, float eta_i, float eta_t) {
    cos_i = clampf(cos_i, -1.0f, 1.0f);
    if (cos_i < 0.0f) {
        float tmp = eta_i;
        eta_i = eta_t;
        eta_t = tmp;
        cos_i = -cos_i;
    }
    float sin_i = __builtin_sqrtf(clampf(1.0f - cos_i * cos_i, 0.0f, 1.0f));
    float sin_t = (eta_i / eta_t) * sin_i;
    if (sin_t >= 1.0f) return 1.0f; /* Total internal reflection */
    float cos_t = __builtin_sqrtf(clampf(1.0f - sin_t * sin_t, 0.0f, 1.0f));
    float r_par = ((eta_t * cos_i) - (eta_i * cos_t)) / ((eta_t * cos_i) + (eta_i * cos_t));
    float r_per = ((eta_i * cos_i) - (eta_t * cos_t)) / ((eta_i * cos_i) + (eta_t * cos_t));
    return 0.5f * (r_par * r_par + r_per * r_per);
}

static inline Vec3 fresnel_schlick(Vec3 f0, float cos_theta) {
    float x = clampf(1.0f - cos_theta, 0.0f, 1.0f);
    float x2 = x * x;
    float x5 = x2 * x2 * x;
    Vec3 one_minus_f0 = v3_sub(v3_splat(1.0f), f0);
    return v3_smadd(one_minus_f0, x5, f0);
}

static inline float ggx_d(float ndh, float alpha2) {
    if (ndh <= 0.0f) return 0.0f;
    float denom = ndh * ndh * (alpha2 - 1.0f) + 1.0f;
    return alpha2 / (BDPT_PI * denom * denom + 1.0e-12f);
}

static inline float ggx_g1(float ndv, float alpha2) {
    if (ndv <= 0.0f) return 0.0f;
    float ndv2 = ndv * ndv;
    return (2.0f * ndv) / (ndv + __builtin_sqrtf(alpha2 + (1.0f - alpha2) * ndv2) + 1.0e-12f);
}

Vec3 bsdf_eval(const Material *m, Vec3 pos, Vec3 ns, Vec3 wo, Vec3 wi) {
    if (m->kind == MAT_DIELECTRIC || m->kind == MAT_EMISSIVE) {
        return v3_splat(0.0f);
    }

    float ndo = v3_dot(ns, wo);
    float ndi = v3_dot(ns, wi);
    if (ndo <= 0.0f || ndi <= 0.0f) {
        return v3_splat(0.0f);
    }

    if (m->kind == MAT_LAMBERT) {
        return v3_scale(m->albedo, BDPT_INV_PI);
    }
    if (m->kind == MAT_MARBLE_LAMBERT) {
        Vec3 alb = scene_eval_marble_albedo(m->albedo, pos);
        return v3_scale(alb, BDPT_INV_PI);
    }
    if (m->kind == MAT_GGX_METAL) {
        Vec3 h = v3_add(wo, wi);
        float h_len2 = v3_len2(h);
        if (h_len2 < 1.0e-10f) return v3_splat(0.0f);
        h = v3_scale(h, 1.0f / __builtin_sqrtf(h_len2));
        float ndh = v3_dot(ns, h);
        float vdh = v3_dot(wo, h);
        if (ndh <= 0.0f || vdh <= 0.0f) return v3_splat(0.0f);
        float alpha = m->roughness * m->roughness;
        if (alpha < 0.01f) alpha = 0.01f;
        float alpha2 = alpha * alpha;
        float d = ggx_d(ndh, alpha2);
        float g = ggx_g1(ndo, alpha2) * ggx_g1(ndi, alpha2);
        Vec3 F = fresnel_schlick(m->albedo, vdh);
        float denom = 4.0f * ndo * ndi + 1.0e-7f;
        return v3_scale(F, (d * g) / denom);
    }
    return v3_splat(0.0f);
}

float bsdf_pdf(const Material *m, Vec3 ns, Vec3 wo, Vec3 wi) {
    if (m->kind == MAT_DIELECTRIC || m->kind == MAT_EMISSIVE) {
        return 0.0f;
    }
    float ndo = v3_dot(ns, wo);
    float ndi = v3_dot(ns, wi);
    if (ndo <= 0.0f || ndi <= 0.0f) {
        return 0.0f;
    }
    if (m->kind == MAT_LAMBERT || m->kind == MAT_MARBLE_LAMBERT) {
        return ndi * BDPT_INV_PI;
    }
    if (m->kind == MAT_GGX_METAL) {
        Vec3 h = v3_add(wo, wi);
        float h_len2 = v3_len2(h);
        if (h_len2 < 1.0e-10f) return 0.0f;
        h = v3_scale(h, 1.0f / __builtin_sqrtf(h_len2));
        float ndh = v3_dot(ns, h);
        float vdh = v3_dot(wo, h);
        if (ndh <= 0.0f || vdh <= 1.0e-6f) return 0.0f;
        float alpha = m->roughness * m->roughness;
        if (alpha < 0.01f) alpha = 0.01f;
        float d = ggx_d(ndh, alpha * alpha);
        return (d * ndh) / (4.0f * vdh);
    }
    return 0.0f;
}

BsdfSample bsdf_sample(const Material *m, Vec3 pos, Vec3 ns, Vec3 wo, float u1, float u2, float u3, TransportMode mode) {
    BsdfSample s;
    s.valid = false;
    s.is_delta = false;
    s.pdf = 0.0f;
    s.f = v3_splat(0.0f);
    s.wi = v3(0.0f, 1.0f, 0.0f);

    if (m->kind == MAT_EMISSIVE) return s;

    if (m->kind == MAT_DIELECTRIC) {
        float cos_o = v3_dot(ns, wo);
        bool entering = cos_o > 0.0f;
        Vec3 n_face = entering ? ns : v3_neg(ns);
        float eta_i = entering ? 1.0f : m->ior;
        float eta_t = entering ? m->ior : 1.0f;
        float eta = eta_i / eta_t;
        float abs_cos_o = absf(cos_o);

        float F = fresnel_dielectric(cos_o, 1.0f, m->ior);
        s.is_delta = true;

        if (u3 < F) {
            /* Specular reflection */
            s.wi = v3_sub(v3_scale(n_face, 2.0f * abs_cos_o), wo);
            float abs_cos_i = absf(v3_dot(ns, s.wi));
            if (abs_cos_i < 1.0e-6f) return s;
            s.pdf = F;
            s.f = v3_scale(m->albedo, F / abs_cos_i);
            s.valid = true;
            return s;
        } else {
            /* Specular Snell refraction */
            float sin2_i = clampf(1.0f - abs_cos_o * abs_cos_o, 0.0f, 1.0f);
            float sin2_t = eta * eta * sin2_i;
            if (sin2_t >= 1.0f) return s;
            float cos_t = __builtin_sqrtf(clampf(1.0f - sin2_t, 0.0f, 1.0f));
            s.wi = v3_norm(v3_add(v3_scale(v3_neg(wo), eta), v3_scale(n_face, eta * abs_cos_o - cos_t)));
            float abs_cos_i = absf(v3_dot(ns, s.wi));
            if (abs_cos_i < 1.0e-6f) return s;
            /* Non-symmetric adjoint BSDF scaling: radiance scales by (eta_i/eta_t)^2 */
            float scale = (mode == TRANSPORT_RADIANCE) ? (eta * eta) : 1.0f;
            s.pdf = 1.0f - F;
            s.f = v3_scale(m->albedo, ((1.0f - F) * scale) / abs_cos_i);
            s.valid = true;
            return s;
        }
    }

    /* Reflection-only surfaces: orient normal into wo hemisphere */
    float ndo = v3_dot(ns, wo);
    if (ndo <= 0.0f) return s;

    Vec3 t_ax, b_ax;
    build_onb(ns, &t_ax, &b_ax);

    if (m->kind == MAT_LAMBERT || m->kind == MAT_MARBLE_LAMBERT) {
        /* Cosine-weighted hemisphere sampling */
        float r = __builtin_sqrtf(clampf(u1, 0.0f, 1.0f));
        float phi = BDPT_TWO_PI * u2;
        float lx = r * cosf(phi);
        float ly = r * sinf(phi);
        float lz = __builtin_sqrtf(clampf(1.0f - u1, 0.0f, 1.0f));
        s.wi = local_to_world(v3(lx, ly, lz), t_ax, b_ax, ns);
        s.pdf = lz * BDPT_INV_PI;
        if (s.pdf <= 1.0e-7f) return s;
        Vec3 alb = (m->kind == MAT_MARBLE_LAMBERT) ? scene_eval_marble_albedo(m->albedo, pos) : m->albedo;
        s.f = v3_scale(alb, BDPT_INV_PI);
        s.valid = true;
        return s;
    }

    if (m->kind == MAT_GGX_METAL) {
        /* GGX Trowbridge-Reitz half-vector importance sampling */
        float alpha = m->roughness * m->roughness;
        if (alpha < 0.01f) alpha = 0.01f;
        float alpha2 = alpha * alpha;
        float cos_theta = __builtin_sqrtf((1.0f - u1) / (1.0f + (alpha2 - 1.0f) * u1 + 1.0e-12f));
        float sin_theta = __builtin_sqrtf(clampf(1.0f - cos_theta * cos_theta, 0.0f, 1.0f));
        float phi = BDPT_TWO_PI * u2;
        Vec3 h = local_to_world(v3(sin_theta * cosf(phi), sin_theta * sinf(phi), cos_theta), t_ax, b_ax, ns);
        float vdh = v3_dot(wo, h);
        if (vdh <= 1.0e-6f) return s;
        s.wi = v3_sub(v3_scale(h, 2.0f * vdh), wo);
        float ndi = v3_dot(ns, s.wi);
        if (ndi <= 1.0e-6f) return s;
        float d = ggx_d(cos_theta, alpha2);
        s.pdf = (d * cos_theta) / (4.0f * vdh);
        if (s.pdf <= 1.0e-7f) return s;
        float g = ggx_g1(ndo, alpha2) * ggx_g1(ndi, alpha2);
        Vec3 F = fresnel_schlick(m->albedo, vdh);
        s.f = v3_scale(F, (d * g) / (4.0f * ndo * ndi + 1.0e-7f));
        s.valid = true;
        return s;
    }

    return s;
}
