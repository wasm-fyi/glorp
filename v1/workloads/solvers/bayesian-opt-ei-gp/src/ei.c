#include "gp.h"

static const double INV_SQRT_2PI = 0.39894228040143267794;
static const double INV_SQRT_2   = 0.70710678118654752440;

// Abramowitz & Stegun 7.1.26 rational erf approximation (max error < 1.5e-7)
static double fast_erf(double x) {
    double sign = (x < 0.0) ? -1.0 : 1.0;
    double ax = fabs(x);
    double t = 1.0 / (1.0 + 0.3275911 * ax);
    double poly = (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t;
    double y = 1.0 - poly * exp(-ax * ax);
    return sign * y;
}

static inline double norm_pdf(double z) {
    return INV_SQRT_2PI * exp(-0.5 * z * z);
}

static inline double norm_cdf(double z) {
    return 0.5 * (1.0 + fast_erf(z * INV_SQRT_2));
}

double expected_improvement(const GpModel *gp, const double *x, double best_y, double xi) {
    double mu = 0.0, sigma = 0.0;
    gp_predict(gp, x, &mu, &sigma);
    if (sigma <= 1e-10) return 0.0;
    double imp = best_y - mu - xi;
    double z = imp / sigma;
    double ei = imp * norm_cdf(z) + sigma * norm_pdf(z);
    return (ei > 0.0) ? ei : 0.0;
}

typedef struct {
    double center[BO_MAX_DIM];
    double half[BO_MAX_DIM];
    double ei;
    double size; // L2 half-diagonal
} DirectRect;

static double rect_size(const double *half, int dim) {
    double s = 0.0;
    for (int d = 0; d < dim; ++d) s += half[d] * half[d];
    return sqrt(s);
}

#define MAX_DIRECT_RECTS 1024

double maximize_ei_direct(const GpModel *gp, double best_y, double xi, int max_iters, double *out_x) {
    static DirectRect rects[MAX_DIRECT_RECTS];
    static int po_idx[MAX_DIRECT_RECTS];
    static uint8_t is_po[MAX_DIRECT_RECTS];
    const int MAX_RECTS = MAX_DIRECT_RECTS;
    int n_rects = 1;
    int dim = gp->dim;

    for (int d = 0; d < dim; ++d) {
        rects[0].center[d] = 0.5;
        rects[0].half[d] = 0.5;
    }
    rects[0].ei = expected_improvement(gp, rects[0].center, best_y, xi);
    rects[0].size = rect_size(rects[0].half, dim);

    double best_ei = rects[0].ei;
    for (int d = 0; d < dim; ++d) out_x[d] = rects[0].center[d];

    for (int iter = 0; iter < max_iters && n_rects + 2 * dim < MAX_RECTS; ++iter) {
        for (int i = 0; i < n_rects; ++i) is_po[i] = 0;

        // Identify potentially optimal rectangles:
        // minimize f(x) = -EI(x) subject to Jones convex-hull lower-right envelope condition
        double f_min = -best_ei;
        double eps_term = 1e-4 * fabs(f_min);
        if (eps_term < 1e-9) eps_term = 1e-9;

        int po_cnt = 0;
        for (int i = 0; i < n_rects; ++i) {
            double fi = -rects[i].ei;
            double si = rects[i].size;
            double max_lo = -1e30;
            double min_hi = 1e30;
            int dominated = 0;

            for (int j = 0; j < n_rects; ++j) {
                if (i == j) continue;
                double fj = -rects[j].ei;
                double sj = rects[j].size;
                if (fabs(sj - si) < 1e-12) {
                    if (fj < fi - 1e-12) {
                        dominated = 1;
                        break;
                    }
                } else if (sj < si) {
                    double slope = (fi - fj) / (si - sj);
                    if (slope > max_lo) max_lo = slope;
                } else {
                    double slope = (fj - fi) / (sj - si);
                    if (slope < min_hi) min_hi = slope;
                }
            }
            if (dominated) continue;
            if (max_lo < 0.0) max_lo = 0.0;
            if (min_hi >= max_lo - 1e-12) {
                // Check epsilon-improvement condition
                if (min_hi > 1e20 || (fi - min_hi * si) <= f_min - eps_term) {
                    is_po[i] = 1;
                    po_idx[po_cnt++] = i;
                }
            }
        }
        if (po_cnt == 0) {
            // Always subdivide the current best rectangle if numerical tie
            int bi = 0;
            for (int i = 1; i < n_rects; ++i) {
                if (rects[i].ei > rects[bi].ei) bi = i;
            }
            po_idx[po_cnt++] = bi;
        }

        for (int p = 0; p < po_cnt; ++p) {
            if (n_rects + 2 * dim >= MAX_RECTS) break;
            int idx = po_idx[p];
            DirectRect cur = rects[idx];

            double max_h = 0.0;
            for (int d = 0; d < dim; ++d) {
                if (cur.half[d] > max_h) max_h = cur.half[d];
            }
            if (max_h < 1e-6) continue;

            // Collect dimensions tying for max_h and evaluate c +- (2/3)*h along each
            int split_dims[BO_MAX_DIM];
            double split_best_ei[BO_MAX_DIM];
            int left_ids[BO_MAX_DIM];
            int right_ids[BO_MAX_DIM];
            int n_splits = 0;

            for (int d = 0; d < dim; ++d) {
                if (cur.half[d] >= max_h - 1e-12) {
                    double delta = (2.0 / 3.0) * cur.half[d];
                    int lid = n_rects++;
                    int rid = n_rects++;
                    rects[lid] = cur;
                    rects[rid] = cur;
                    rects[lid].center[d] = cur.center[d] - delta;
                    rects[rid].center[d] = cur.center[d] + delta;
                    rects[lid].ei = expected_improvement(gp, rects[lid].center, best_y, xi);
                    rects[rid].ei = expected_improvement(gp, rects[rid].center, best_y, xi);

                    if (rects[lid].ei > best_ei) {
                        best_ei = rects[lid].ei;
                        for (int k = 0; k < dim; ++k) out_x[k] = rects[lid].center[k];
                    }
                    if (rects[rid].ei > best_ei) {
                        best_ei = rects[rid].ei;
                        for (int k = 0; k < dim; ++k) out_x[k] = rects[rid].center[k];
                    }

                    split_dims[n_splits] = d;
                    split_best_ei[n_splits] = (rects[lid].ei > rects[rid].ei) ? rects[lid].ei : rects[rid].ei;
                    left_ids[n_splits] = lid;
                    right_ids[n_splits] = rid;
                    n_splits++;
                }
            }

            // Jones' order: trisect highest-EI (lowest-f) dimension first so larger rectangles keep better children
            for (int a = 0; a < n_splits; ++a) {
                for (int b = a + 1; b < n_splits; ++b) {
                    if (split_best_ei[b] > split_best_ei[a]) {
                        double te = split_best_ei[a]; split_best_ei[a] = split_best_ei[b]; split_best_ei[b] = te;
                        int td = split_dims[a]; split_dims[a] = split_dims[b]; split_dims[b] = td;
                        int tl = left_ids[a]; left_ids[a] = left_ids[b]; left_ids[b] = tl;
                        int tr = right_ids[a]; right_ids[a] = right_ids[b]; right_ids[b] = tr;
                    }
                }
            }

            for (int s = 0; s < n_splits; ++s) {
                int d = split_dims[s];
                double nh = cur.half[d] / 3.0;
                cur.half[d] = nh;
                for (int k = s; k < n_splits; ++k) {
                    rects[left_ids[k]].half[d] = nh;
                    rects[right_ids[k]].half[d] = nh;
                }
            }
            cur.size = rect_size(cur.half, dim);
            rects[idx] = cur;
            for (int s = 0; s < n_splits; ++s) {
                rects[left_ids[s]].size = rect_size(rects[left_ids[s]].half, dim);
                rects[right_ids[s]].size = rect_size(rects[right_ids[s]].half, dim);
            }
        }
    }

    // Brief coordinate-pattern polish around best DIRECT center
    double step = 0.04;
    for (int round = 0; round < 6; ++round) {
        for (int d = 0; d < dim; ++d) {
            double orig = out_x[d];
            double cand_lo = orig - step;
            if (cand_lo < 0.0) cand_lo = 0.0;
            out_x[d] = cand_lo;
            double e_lo = expected_improvement(gp, out_x, best_y, xi);

            double cand_hi = orig + step;
            if (cand_hi > 1.0) cand_hi = 1.0;
            out_x[d] = cand_hi;
            double e_hi = expected_improvement(gp, out_x, best_y, xi);

            if (e_lo > best_ei && e_lo >= e_hi) {
                best_ei = e_lo;
                out_x[d] = cand_lo;
            } else if (e_hi > best_ei) {
                best_ei = e_hi;
                out_x[d] = cand_hi;
            } else {
                out_x[d] = orig;
            }
        }
        step *= 0.5;
    }

    return best_ei;
}
