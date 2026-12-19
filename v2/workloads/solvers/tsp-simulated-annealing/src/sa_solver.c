#include "sa_solver.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>
#include <math.h>

static void build_tsp_dist_simd(int32_t n, const float *x, const float *y, int32_t *dist) {
    for (int32_t i = 0; i < n; ++i) {
        v128_t xi = wasm_f32x4_splat(x[i]);
        v128_t yi = wasm_f32x4_splat(y[i]);
        int32_t *row = &dist[i * n];
        int32_t j = 0;
        for (; j + 4 <= n; j += 4) {
            v128_t xj = wasm_v128_load(&x[j]);
            v128_t yj = wasm_v128_load(&y[j]);
            v128_t dx = wasm_f32x4_sub(xi, xj);
            v128_t dy = wasm_f32x4_sub(yi, yj);
            v128_t d = wasm_f32x4_sqrt(wasm_f32x4_add(wasm_f32x4_mul(dx, dx), wasm_f32x4_mul(dy, dy)));
            v128_t rounded = wasm_f32x4_add(d, wasm_f32x4_splat(0.5f));
            wasm_v128_store(&row[j], wasm_i32x4_trunc_sat_f32x4(rounded));
        }
        for (; j < n; ++j) {
            float dx = x[i] - x[j];
            float dy = y[i] - y[j];
            row[j] = (int32_t)(sqrtf(dx * dx + dy * dy) + 0.5f);
        }
        row[i] = 0;
    }
}

static int64_t tsp_tour_cost(int32_t n, const int32_t *dist, const int32_t *tour) {
    int64_t sum = 0;
    for (int32_t i = 0; i < n; ++i) {
        int32_t a = tour[i];
        int32_t b = tour[(i + 1 == n) ? 0 : (i + 1)];
        sum += dist[a * n + b];
    }
    return sum;
}

static void reverse_segment(int32_t *tour, int32_t n, int32_t l, int32_t r) {
    // Reverses subarray tour[l..r] (l <= r)
    (void)n;
    while (l < r) {
        int32_t tmp = tour[l];
        tour[l] = tour[r];
        tour[r] = tmp;
        l++;
        r--;
    }
}

/// Lam-Delosme target acceptance probability curve over normalized progress t in [0, 1].
static inline double lam_target_rate(double t) {
    if (t < 0.15) {
        return 0.44 + 0.56 * pow(560.0, -t / 0.15);
    } else if (t < 0.65) {
        return 0.44;
    } else {
        return 0.44 * pow(440.0, -(t - 0.65) / 0.35);
    }
}

static inline double next_uniform01(uint64_t *rng) {
    uint64_t r = glorp_splitmix64(rng);
    return (double)(r >> 11) * (1.0 / 9007199254740992.0);
}

SAResult solve_tsp_sa(int32_t n, const float *x, const float *y,
                      int32_t steps, CoolingMode mode, uint64_t seed) {
    SAResult res = {0};
    res.n = n;
    res.total_steps = steps;

    int32_t *dist = (int32_t *)glorp_malloc((size_t)n * (size_t)n * sizeof(int32_t));
    build_tsp_dist_simd(n, x, y, dist);

    int32_t *tour = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    res.best_perm = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    // Deterministic shuffled initial tour
    uint64_t rng = seed;
    for (int32_t i = 0; i < n; ++i) tour[i] = i;
    for (int32_t i = n - 1; i > 1; --i) {
        int32_t j = 1 + (int32_t)(glorp_splitmix64(&rng) % (uint64_t)i);
        int32_t tmp = tour[i];
        tour[i] = tour[j];
        tour[j] = tmp;
    }

    int64_t cur_cost = tsp_tour_cost(n, dist, tour);
    int64_t best_cost = cur_cost;
    res.init_cost = cur_cost;
    for (int32_t i = 0; i < n; ++i) res.best_perm[i] = tour[i];

    // Estimate initial temperature from average edge length
    double avg_edge = (double)cur_cost / (double)n;
    double temp = avg_edge * 0.6;
    double min_temp = 0.05;
    double alpha = pow(min_temp / temp, 1.0 / (double)(steps / 32 + 1));

    double rho = 0.5;
    double lam_beta = 1.0 / temp;
    const double rho_alpha = 0.01;

    for (int32_t step = 0; step < steps; ++step) {
        // Choose between O(1) 2-opt (85%) and O(1) city swap/relocate (15%)
        uint64_t r = glorp_splitmix64(&rng);
        int32_t i = (int32_t)(r % (uint64_t)n);
        int32_t j = (int32_t)((r >> 24) % (uint64_t)n);
        if (i == j) continue;
        if (i > j) { int32_t t = i; i = j; j = t; }
        if (j - i < 2 || (i == 0 && j == n - 1)) continue;

        int32_t a = tour[i];
        int32_t b = tour[i + 1];
        int32_t c = tour[j];
        int32_t d = tour[(j + 1 == n) ? 0 : (j + 1)];

        int64_t delta = ((int64_t)dist[a * n + c] + (int64_t)dist[b * n + d]) -
                        ((int64_t)dist[a * n + b] + (int64_t)dist[c * n + d]);

        bool accept = false;
        if (delta <= 0) {
            accept = true;
        } else {
            double p = exp(-(double)delta * lam_beta);
            if (next_uniform01(&rng) < p) accept = true;
        }

        if (accept) {
            reverse_segment(tour, n, i + 1, j);
            cur_cost += delta;
            res.accepted_moves++;
            if (cur_cost < best_cost) {
                best_cost = cur_cost;
                for (int32_t k = 0; k < n; ++k) res.best_perm[k] = tour[k];
            }
        }

        if (mode == COOLING_LAM) {
            rho = (1.0 - rho_alpha) * rho + (accept ? rho_alpha : 0.0);
            if ((step & 15) == 15) {
                double prog = (double)step / (double)steps;
                double target = lam_target_rate(prog);
                double err = rho - target;
                // Proportional-multiplicative temperature adjustment
                double factor = exp(err * 0.35);
                if (factor > 1.08) factor = 1.08;
                if (factor < 0.90) factor = 0.90;
                temp *= factor;
                if (temp < min_temp) temp = min_temp;
                if (temp > avg_edge * 2.0) temp = avg_edge * 2.0;
                lam_beta = 1.0 / temp;
            }
        } else {
            if ((step & 31) == 31) {
                temp *= alpha;
                if (temp < min_temp) temp = min_temp;
                lam_beta = 1.0 / temp;
            }
        }
    }

    // Final exact tour verification
    res.best_cost = tsp_tour_cost(n, dist, res.best_perm);
    return res;
}

static int64_t qap_full_cost_simd(int32_t n, const int32_t *flow, const int32_t *dist, const int32_t *perm) {
    int64_t total = 0;
    int32_t *d_mapped = (int32_t *)glorp_malloc((size_t)((n + 3) & ~3) * sizeof(int32_t));
    for (int32_t i = 0; i < n; ++i) {
        const int32_t *frow = &flow[i * n];
        const int32_t *drow = &dist[perm[i] * n];
        for (int32_t j = 0; j < n; ++j) {
            d_mapped[j] = drow[perm[j]];
        }
        v128_t acc = wasm_i32x4_splat(0);
        int32_t j = 0;
        for (; j + 4 <= n; j += 4) {
            v128_t fv = wasm_v128_load(&frow[j]);
            v128_t dv = wasm_v128_load(&d_mapped[j]);
            acc = wasm_i32x4_add(acc, wasm_i32x4_mul(fv, dv));
        }
        total += (int64_t)wasm_i32x4_extract_lane(acc, 0) +
                 (int64_t)wasm_i32x4_extract_lane(acc, 1) +
                 (int64_t)wasm_i32x4_extract_lane(acc, 2) +
                 (int64_t)wasm_i32x4_extract_lane(acc, 3);
        for (; j < n; ++j) {
            total += (int64_t)frow[j] * (int64_t)d_mapped[j];
        }
    }
    glorp_free(d_mapped);
    return total;
}

static int64_t qap_swap_delta(int32_t n, const int32_t *flow, const int32_t *dist,
                              const int32_t *p, int32_t r, int32_t s) {
    int32_t pr = p[r];
    int32_t ps = p[s];
    int64_t delta = 0;
    for (int32_t k = 0; k < n; ++k) {
        if (k == r || k == s) continue;
        int32_t pk = p[k];
        int32_t df_r = flow[r * n + k] - flow[s * n + k];
        int32_t df_c = flow[k * n + r] - flow[k * n + s];
        int32_t dd_r = dist[ps * n + pk] - dist[pr * n + pk];
        int32_t dd_c = dist[pk * n + ps] - dist[pk * n + pr];
        delta += (int64_t)df_r * (int64_t)dd_r + (int64_t)df_c * (int64_t)dd_c;
    }
    delta += (int64_t)(flow[r * n + s] - flow[s * n + r]) *
             (int64_t)(dist[ps * n + pr] - dist[pr * n + ps]);
    return delta;
}

SAResult solve_qap_sa(int32_t n, const int32_t *flow, const int32_t *dist,
                      int32_t steps, CoolingMode mode, uint64_t seed) {
    SAResult res = {0};
    res.n = n;
    res.total_steps = steps;

    int32_t *perm = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    res.best_perm = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    uint64_t rng = seed;
    for (int32_t i = 0; i < n; ++i) perm[i] = i;
    for (int32_t i = n - 1; i > 0; --i) {
        int32_t j = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)(i + 1));
        int32_t tmp = perm[i];
        perm[i] = perm[j];
        perm[j] = tmp;
    }

    int64_t cur_cost = qap_full_cost_simd(n, flow, dist, perm);
    int64_t best_cost = cur_cost;
    res.init_cost = cur_cost;
    for (int32_t i = 0; i < n; ++i) res.best_perm[i] = perm[i];

    double temp = (double)cur_cost * 0.04;
    if (temp < 10.0) temp = 10.0;
    double min_temp = 0.25;
    double alpha = pow(min_temp / temp, 1.0 / (double)(steps / 16 + 1));
    double rho = 0.5;
    double beta = 1.0 / temp;

    for (int32_t step = 0; step < steps; ++step) {
        uint64_t rv = glorp_splitmix64(&rng);
        int32_t r = (int32_t)(rv % (uint64_t)n);
        int32_t s = (int32_t)((rv >> 24) % (uint64_t)n);
        if (r == s) continue;

        int64_t delta = qap_swap_delta(n, flow, dist, perm, r, s);
        bool accept = false;
        if (delta <= 0) {
            accept = true;
        } else {
            double p = exp(-(double)delta * beta);
            if (next_uniform01(&rng) < p) accept = true;
        }

        if (accept) {
            int32_t tmp = perm[r];
            perm[r] = perm[s];
            perm[s] = tmp;
            cur_cost += delta;
            res.accepted_moves++;
            if (cur_cost < best_cost) {
                best_cost = cur_cost;
                for (int32_t k = 0; k < n; ++k) res.best_perm[k] = perm[k];
            }
        }

        if (mode == COOLING_LAM) {
            rho = 0.985 * rho + (accept ? 0.015 : 0.0);
            if ((step & 15) == 15) {
                double target = lam_target_rate((double)step / (double)steps);
                double factor = exp((rho - target) * 0.4);
                if (factor > 1.08) factor = 1.08;
                if (factor < 0.88) factor = 0.88;
                temp *= factor;
                if (temp < min_temp) temp = min_temp;
                beta = 1.0 / temp;
            }
        } else if ((step & 15) == 15) {
            temp *= alpha;
            if (temp < min_temp) temp = min_temp;
            beta = 1.0 / temp;
        }
    }

    res.best_cost = qap_full_cost_simd(n, flow, dist, res.best_perm);
    return res;
}
