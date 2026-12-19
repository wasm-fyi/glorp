#include "lpc_formant.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdlib.h>

typedef struct {
    double a1;
    double a2;
    double z1;
    double z2;
} resonator_t;

static void resonator_set(resonator_t *r, double freq_hz, double bw_hz) {
    double rad = exp(-M_PI * bw_hz / SAMPLE_RATE_HZ);
    double theta = (2.0 * M_PI * freq_hz) / SAMPLE_RATE_HZ;
    r->a1 = -2.0 * rad * cos(theta);
    r->a2 = rad * rad;
}

static double resonator_step(resonator_t *r, double x) {
    double y = x - r->a1 * r->z1 - r->a2 * r->z2;
    r->z2 = r->z1;
    r->z1 = y;
    return y;
}

/*
 * Synthesizes a 10,400-sample glottal-pulse excited diphthong speech sequence
 * smoothly gliding through vowels /a/ -> /i/ -> /u/ -> /e/ -> /o/ at 10 kHz.
 */
static void synthesize_speech_track(double *pcm, int32_t len) {
    static const double vf[5][4] = {
        {730.0, 1090.0, 2440.0, 3400.0}, /* /a/ */
        {270.0, 2290.0, 3010.0, 3600.0}, /* /i/ */
        {300.0,  870.0, 2240.0, 3300.0}, /* /u/ */
        {530.0, 1840.0, 2480.0, 3500.0}, /* /e/ */
        {570.0,  840.0, 2410.0, 3450.0}, /* /o/ */
    };
    static const double vb[4] = {75.0, 105.0, 140.0, 210.0};

    resonator_t res[4];
    for (int i = 0; i < 4; i++) {
        res[i].z1 = 0.0;
        res[i].z2 = 0.0;
    }

    double f0_phase = 0.0;
    double prev_glottal = 0.0;
    uint64_t rng = 0x5350454543483031ULL;

    for (int32_t n = 0; n < len; n++) {
        double u = (double)n / (double)(len - 1);
        double seg_f = u * 4.0;
        int seg = (int)seg_f;
        if (seg > 3) seg = 3;
        double frac = seg_f - (double)seg;

        /* Smoothly interpolate vocal-tract formant resonators every 16 samples */
        if ((n & 15) == 0) {
            for (int k = 0; k < 4; k++) {
                double fk = vf[seg][k] + (vf[seg + 1][k] - vf[seg][k]) * frac;
                resonator_set(&res[k], fk, vb[k]);
            }
        }

        /* Pitch contour (125 Hz -> 142 Hz -> 112 Hz) + Rosenberg-like glottal pulse */
        double f0 = 125.0 + 17.0 * sin(2.0 * M_PI * u) - 10.0 * u;
        f0_phase += f0 / SAMPLE_RATE_HZ;
        if (f0_phase >= 1.0) f0_phase -= 1.0;

        double g = 0.0;
        if (f0_phase < 0.40) {
            double p = f0_phase / 0.40;
            g = 0.5 * (1.0 - cos(M_PI * p));
        } else if (f0_phase < 0.56) {
            double p = (f0_phase - 0.40) / 0.16;
            g = cos(0.5 * M_PI * p);
        }
        /* Glottal flow derivative + slight aspiration noise */
        double dg = (g - prev_glottal) * 14.0;
        prev_glottal = g;
        double aspir = ((double)(int32_t)(glorp_splitmix64(&rng) >> 33) / 2147483648.0 - 0.5) * 0.004;

        double x = dg + aspir;
        for (int k = 0; k < 4; k++) {
            x = resonator_step(&res[k], x) * 0.35;
        }
        pcm[n] = x;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    fmt_mem_reset();

    double *pcm = (double *)glorp_malloc((size_t)TRACK_LEN * sizeof(double));
    int32_t *quant_out = (int32_t *)glorp_malloc((size_t)(NUM_FRAMES * MAX_FORMANTS * 2) * sizeof(int32_t));
    if (!pcm || !quant_out) return 0;

    synthesize_speech_track(pcm, TRACK_LEN);

    double a_poly[LPC_ORDER + 1];
    cpx_t roots[LPC_ORDER];
    frame_formants_t ff;
    float f_buf[MAX_FORMANTS];
    float b_buf[MAX_FORMANTS];

    int32_t total_iters = 0;
    int32_t total_poles = 0;
    int32_t vowel_hist[5] = {0, 0, 0, 0, 0};

    for (int32_t fr = 0; fr < NUM_FRAMES; fr++) {
        double pred_err = 0.0;
        lpc_compute_frame(pcm + fr * HOP_LEN, FRAME_LEN, a_poly, &pred_err);
        int32_t iters = durand_kerner_solve(a_poly, LPC_ORDER, roots, 48);
        ff.dk_iters = iters;
        extract_sorted_formants(roots, LPC_ORDER, &ff);

        total_iters += iters;
        total_poles += ff.num_poles;

        for (int m = 0; m < MAX_FORMANTS; m++) {
            f_buf[m] = (float)ff.f_hz[m];
            b_buf[m] = (float)ff.b_hz[m];
            quant_out[(fr * MAX_FORMANTS + m) * 2 + 0] = (int32_t)(ff.f_hz[m] + 0.5);
            quant_out[(fr * MAX_FORMANTS + m) * 2 + 1] = (int32_t)(ff.b_hz[m] + 0.5);
        }

        fmt_mem_store_frame(fr, f_buf, b_buf);
        int32_t vcls = fmt_mem_classify_vowel(fr);
        if (vcls >= 0 && vcls < 5) {
            vowel_hist[vcls]++;
        }
    }

    uint64_t h = XXH64(quant_out, (size_t)(NUM_FRAMES * MAX_FORMANTS * 2) * sizeof(int32_t), 0x4C504352ULL);
    h = glorp_fnv1a64_u64(h, fmt_mem_digest(NUM_FRAMES));
    h = glorp_fnv1a64_u64(h, (uint64_t)total_iters);
    h = glorp_fnv1a64_u64(h, (uint64_t)total_poles);
    for (int v = 0; v < 5; v++) {
        h = glorp_fnv1a64_u64(h, (uint64_t)vowel_hist[v]);
    }
    return h;
}
