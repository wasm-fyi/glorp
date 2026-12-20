#include "hosek_sky.h"
#include "hosek_data.h"
#include "math.h"
#include <wasm_simd128.h>

static double clamp_d(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

static double acos_safe(double c) {
    c = clamp_d(c, -1.0, 1.0);
    double s = sqrt(clamp_d(1.0 - c * c, 0.0, 1.0));
    return atan2(s, c);
}

static double eval_quintic_bezier(double x, const double c[6]) {
    double omx = 1.0 - x;
    double omx2 = omx * omx;
    double x2 = x * x;
    double b0 = omx2 * omx2 * omx;
    double b1 = 5.0 * x * omx2 * omx2;
    double b2 = 10.0 * x2 * omx2 * omx;
    double b3 = 10.0 * x2 * x * omx2;
    double b4 = 5.0 * x2 * x2 * omx;
    double b5 = x2 * x2 * x;
    return b0 * c[0] + b1 * c[1] + b2 * c[2] + b3 * c[3] + b4 * c[4] + b5 * c[5];
}

void hosek_sky_init(
    HosekSkyState *sky,
    double solar_elevation,
    double sun_azimuth,
    double turbidity,
    double albedo
) {
    double elev = clamp_d(solar_elevation, 0.01, M_PI * 0.499);
    double turb = clamp_d(turbidity, 1.0, 10.0);
    double alb  = clamp_d(albedo, 0.0, 1.0);

    sky->solar_elevation = elev;
    sky->turbidity = turb;
    sky->albedo = alb;

    double ce = cos(elev);
    double se = sin(elev);
    sky->sun_dir[0] = ce * cos(sun_azimuth);
    sky->sun_dir[1] = se;
    sky->sun_dir[2] = ce * sin(sun_azimuth);

    /* Hosek-Wilkie elevation parameterization x = (elev / (pi/2))^(1/3) */
    double u = elev / (M_PI * 0.5);
    double x = pow(u, 1.0 / 3.0);

    double t_norm = turb - 1.0;

    for (int ch = 0; ch < 3; ch++) {
        for (int p = 0; p < 9; p++) {
            double ctrl[6];
            for (int k = 0; k < 6; k++) {
                double turb_gain = 1.0 + HOSEK_TURB_SLOPE[p] * t_norm;
                /* Blue scatters more strongly at high turbidity & low sun */
                double spectral_scale = (ch == 2) ? 1.15 : ((ch == 0) ? 0.92 : 1.0);
                ctrl[k] = HOSEK_BASE_PARAMS[ch][p] +
                          HOSEK_ELEV_CURVE[k][p] * spectral_scale * turb_gain +
                          HOSEK_ALBEDO_SLOPE[p] * alb * (0.4 + 0.6 * u);
            }
            double val = eval_quintic_bezier(x, ctrl);
            if (p == 7) {
                /* Mie anisotropy g must stay in (-0.98, 0.98) to avoid division by zero */
                val = clamp_d(val, 0.10, 0.94);
            }
            sky->configs[ch][p] = val;
        }

        /* Expected sky radiance scale Z increases with solar elevation & turbidity */
        double airmass = 1.0 / (se + 0.15 * pow(elev * 57.2957795 + 3.885, -1.253));
        double extinction = exp(-0.085 * airmass * (0.6 + 0.4 * (ch == 2 ? 1.35 : (ch == 1 ? 1.0 : 0.72))));
        sky->radiances[ch] = HOSEK_RADIANCE_BASE[ch] * (0.32 + 0.68 * u) *
                             (1.0 + 0.08 * t_norm) * (1.0 + 0.12 * alb) * extinction;
    }
}

static float eval_channel(const double cfg[9], double rad, double cos_theta, double gamma, double cos_gamma) {
    double A = cfg[0], B = cfg[1], C = cfg[2], D = cfg[3], E = cfg[4];
    double F = cfg[5], G = cfg[6], H = cfg[7], I = cfg[8];

    double expM = exp(E * gamma);
    double rayM = cos_gamma * cos_gamma;
    double denom = 1.0 + H * H - 2.0 * H * cos_gamma;
    if (denom < 1e-6) denom = 1e-6;
    double mieM = (1.0 + rayM) / (denom * sqrt(denom));
    double zenith = sqrt(cos_theta);

    double term1 = 1.0 + A * exp(B / (cos_theta + 0.01));
    double term2 = C + D * expM + F * rayM + G * mieM + I * zenith;
    double res = rad * term1 * term2;
    if (res < 0.0) res = 0.0;
    return (float)res;
}

void hosek_eval_rgb(const HosekSkyState *sky, double vx, double vy, double vz, float *out_rgb) {
    double cos_theta = vy < 0.0 ? 0.0 : (vy > 1.0 ? 1.0 : vy);
    double cos_gamma = clamp_d(vx * sky->sun_dir[0] + vy * sky->sun_dir[1] + vz * sky->sun_dir[2], -1.0, 1.0);
    double gamma = acos_safe(cos_gamma);

    for (int ch = 0; ch < 3; ch++) {
        float val = eval_channel(sky->configs[ch], sky->radiances[ch], cos_theta, gamma, cos_gamma);

        /* Solar disk + Hosek-Wilkie limb darkening */
        const double SUN_ANGULAR_RADIUS = 0.022; /* widened slightly for discrete dome sampling */
        if (gamma < SUN_ANGULAR_RADIUS) {
            double r_norm = gamma / SUN_ANGULAR_RADIUS;
            double mu = sqrt(clamp_d(1.0 - r_norm * r_norm, 0.0, 1.0));
            double limb = 0.0;
            double mu_pow = 1.0;
            for (int k = 0; k < 6; k++) {
                limb += HOSEK_LIMB_DARKENING[ch][k] * mu_pow;
                mu_pow *= mu;
            }
            if (limb < 0.0) limb = 0.0;
            double sun_boost = (ch == 0 ? 85.0 : (ch == 1 ? 78.0 : 62.0)) * limb;
            val += (float)sun_boost;
        }
        out_rgb[ch] = val;
    }
}

void hosek_eval_dome_simd4(
    const HosekSkyState *sky,
    const float *vx4,
    const float *vy4,
    const float *vz4,
    float *out_r4,
    float *out_g4,
    float *out_b4
) {
    /* Vectorized dot product + cos_theta + Mie scattering term across 4 view rays */
    v128_t vx = wasm_v128_load(vx4);
    v128_t vy = wasm_v128_load(vy4);
    v128_t vz = wasm_v128_load(vz4);

    v128_t sx = wasm_f32x4_splat((float)sky->sun_dir[0]);
    v128_t sy = wasm_f32x4_splat((float)sky->sun_dir[1]);
    v128_t sz = wasm_f32x4_splat((float)sky->sun_dir[2]);

    v128_t zero = wasm_f32x4_splat(0.0f);
    v128_t one  = wasm_f32x4_splat(1.0f);
    v128_t mone = wasm_f32x4_splat(-1.0f);

    v128_t v_cos_theta = wasm_f32x4_min(wasm_f32x4_max(vy, zero), one);
    v128_t dot = wasm_f32x4_add(
        wasm_f32x4_add(wasm_f32x4_mul(vx, sx), wasm_f32x4_mul(vy, sy)),
        wasm_f32x4_mul(vz, sz)
    );
    v128_t v_cos_gamma = wasm_f32x4_min(wasm_f32x4_max(dot, mone), one);
    v128_t v_rayM = wasm_f32x4_mul(v_cos_gamma, v_cos_gamma);
    v128_t v_zenith = wasm_f32x4_sqrt(v_cos_theta);

    float cos_theta_arr[4], cos_gamma_arr[4], rayM_arr[4], zenith_arr[4];
    wasm_v128_store(cos_theta_arr, v_cos_theta);
    wasm_v128_store(cos_gamma_arr, v_cos_gamma);
    wasm_v128_store(rayM_arr, v_rayM);
    wasm_v128_store(zenith_arr, v_zenith);

    float *outs[3] = { out_r4, out_g4, out_b4 };

    for (int lane = 0; lane < 4; lane++) {
        double ct = (double)cos_theta_arr[lane];
        double cg = (double)cos_gamma_arr[lane];
        double gamma = acos_safe(cg);
        double rayM = (double)rayM_arr[lane];
        double zenith = (double)zenith_arr[lane];

        for (int ch = 0; ch < 3; ch++) {
            const double *cfg = sky->configs[ch];
            double H = cfg[7];
            double denom = 1.0 + H * H - 2.0 * H * cg;
            if (denom < 1e-6) denom = 1e-6;
            double mieM = (1.0 + rayM) / (denom * sqrt(denom));
            double term1 = 1.0 + cfg[0] * exp(cfg[1] / (ct + 0.01));
            double term2 = cfg[2] + cfg[3] * exp(cfg[4] * gamma) + cfg[5] * rayM + cfg[6] * mieM + cfg[8] * zenith;
            double res = sky->radiances[ch] * term1 * term2;
            if (res < 0.0) res = 0.0;

            if (gamma < 0.022) {
                double rn = gamma / 0.022;
                double mu = sqrt(clamp_d(1.0 - rn * rn, 0.0, 1.0));
                double limb = 0.0, mp = 1.0;
                for (int k = 0; k < 6; k++) {
                    limb += HOSEK_LIMB_DARKENING[ch][k] * mp;
                    mp *= mu;
                }
                if (limb > 0.0) {
                    res += (ch == 0 ? 85.0 : (ch == 1 ? 78.0 : 62.0)) * limb;
                }
            }
            outs[ch][lane] = (float)res;
        }
    }
}
