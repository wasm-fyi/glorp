#include "grasp.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static uint64_t quantize_f64(double x) {
    if (fabs(x) < 1e-12) return 0;
    int64_t q = (int64_t)floor(x * 1e6 + 0.5);
    return (uint64_t)q;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t results_buf[256];
    size_t rlen = 0;

    /* Object 1: Precision 4-fingered grasp on rectangular prism / box */
    static const ContactPoint box_contacts[4] = {
        {{ 0.050,  0.020,  0.012}, {-1.0,  0.0,  0.0}},
        {{ 0.050, -0.022, -0.010}, {-1.0,  0.0,  0.0}},
        {{-0.050,  0.018, -0.015}, { 1.0,  0.0,  0.0}},
        {{-0.050, -0.019,  0.014}, { 1.0,  0.0,  0.0}},
    };

    /* Object 2: 4-fingered tetrahedral grasp on asymmetric polyhedron */
    static const ContactPoint poly_contacts[4] = {
        {{ 0.000,  0.000,  0.080}, { 0.00,  0.00, -1.00}},
        {{ 0.072,  0.000, -0.026}, {-0.94,  0.00,  0.34}},
        {{-0.036,  0.062, -0.026}, { 0.47, -0.81,  0.34}},
        {{-0.036, -0.062, -0.026}, { 0.47,  0.81,  0.34}},
    };

    /* Object 3: 5-fingered power grasp on L-bracket handle */
    static const ContactPoint bracket_contacts[5] = {
        {{ 0.045,  0.030,  0.010}, {-0.85, -0.52,  0.00}},
        {{ 0.045, -0.030, -0.012}, {-0.85,  0.52,  0.00}},
        {{-0.040,  0.000,  0.035}, { 0.70,  0.00, -0.71}},
        {{-0.040,  0.025, -0.035}, { 0.70, -0.25,  0.67}},
        {{-0.040, -0.025, -0.035}, { 0.70,  0.25,  0.67}},
    };

    /* Object 4: Degenerate non-force-closure unilateral pinch (same halfspace) */
    static const ContactPoint bad_contacts[3] = {
        {{ 0.040,  0.030,  0.000}, {-0.80, -0.60,  0.00}},
        {{ 0.040, -0.030,  0.000}, {-0.80,  0.60,  0.00}},
        {{ 0.042,  0.000,  0.035}, {-0.90,  0.00, -0.43}},
    };

    const double mus[3] = {0.30, 0.55, 0.85};
    const double scales[2] = {0.05, 0.08};
    Vec3 com = {0.0, 0.0, 0.0};

    for (int m = 0; m < 3; m++) {
        for (int s = 0; s < 2; s++) {
            GraspEvalResult batch[4];
            batch[0] = eval_ferrari_canny(box_contacts, 4, com, mus[m], 6, scales[s]);
            batch[1] = eval_ferrari_canny(poly_contacts, 4, com, mus[m], 6, scales[s]);
            batch[2] = eval_ferrari_canny(bracket_contacts, 5, com, mus[m], 6, scales[s]);
            batch[3] = eval_ferrari_canny(bad_contacts, 3, com, mus[m], 6, scales[s]);

            for (int k = 0; k < 4; k++) {
                results_buf[rlen++] = (uint64_t)batch[k].force_closure;
                results_buf[rlen++] = (uint64_t)batch[k].active_facets;
                results_buf[rlen++] = (uint64_t)batch[k].total_facets;
                results_buf[rlen++] = quantize_f64(batch[k].gws_radius);
                results_buf[rlen++] = quantize_f64(batch[k].avg_margin);
            }
        }
    }

    /* Perturbed COM sweep on polyhedron grasp */
    for (int p = 0; p < 6; p++) {
        double angle = 0.7 * (double)p;
        Vec3 shifted_com = {0.008 * cos(angle), 0.008 * sin(angle), 0.004 * (double)(p - 2)};
        GraspEvalResult rp = eval_ferrari_canny(poly_contacts, 4, shifted_com, 0.6, 6, 0.06);
        results_buf[rlen++] = (uint64_t)rp.force_closure;
        results_buf[rlen++] = quantize_f64(rp.gws_radius);
        results_buf[rlen++] = (uint64_t)rp.active_facets;
    }

    return XXH64(results_buf, rlen * sizeof(uint64_t), 0x47524153503644ULL);
}
