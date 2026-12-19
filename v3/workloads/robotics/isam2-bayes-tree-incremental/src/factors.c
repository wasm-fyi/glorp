#include "isam2.h"

/* Huber robust scale weight sqrt(w) for linearizing whitened factors */
static inline double huber_sqrt_weight(double err_norm, double delta) {
    if (delta <= 0.0 || err_norm <= delta) return 1.0;
    return sqrt(delta / err_norm);
}

/* Linearize a single SE(2) or landmark factor around current linearization point Theta */
void factor_linearize(const ISAM2Solver *s, SlamFactor *f) {
    if (f->kind == FAC_PRIOR_POSE) {
        const SlamVar *v0 = &s->vars[f->v0];
        f->rows = 3;
        f->d0 = 3;
        f->d1 = 0;
        double ex = v0->theta[0] - f->meas[0];
        double ey = v0->theta[1] - f->meas[1];
        double et = wrap_pi(v0->theta[2] - f->meas[2]);

        for (int i = 0; i < 9; i++) { f->a0[i] = 0.0; f->a1[i] = 0.0; }
        f->a0[0] = f->sqrt_info[0];
        f->a0[4] = f->sqrt_info[1];
        f->a0[8] = f->sqrt_info[2];
        f->b[0] = -f->sqrt_info[0] * ex;
        f->b[1] = -f->sqrt_info[1] * ey;
        f->b[2] = -f->sqrt_info[2] * et;
    } else if (f->kind == FAC_BETWEEN_POSE) {
        /* Relative SE(2) factor: h(p0, p1) = R(th0)^T * (t1 - t0), th1 - th0 */
        const SlamVar *p0 = &s->vars[f->v0];
        const SlamVar *p1 = &s->vars[f->v1];
        double c = cos(p0->theta[2]);
        double sn = sin(p0->theta[2]);
        double dx = p1->theta[0] - p0->theta[0];
        double dy = p1->theta[1] - p0->theta[1];

        double pred_x =  c * dx + sn * dy;
        double pred_y = -sn * dx + c * dy;
        double pred_t = wrap_pi(p1->theta[2] - p0->theta[2]);

        double ex = pred_x - f->meas[0];
        double ey = pred_y - f->meas[1];
        double et = wrap_pi(pred_t - f->meas[2]);

        double wx = f->sqrt_info[0] * ex;
        double wy = f->sqrt_info[1] * ey;
        double wt = f->sqrt_info[2] * et;
        double hw = huber_sqrt_weight(sqrt(wx * wx + wy * wy + wt * wt), f->huber_delta);

        double s0 = f->sqrt_info[0] * hw;
        double s1 = f->sqrt_info[1] * hw;
        double s2 = f->sqrt_info[2] * hw;

        f->rows = 3;
        f->d0 = 3;
        f->d1 = 3;

        /* d(pred)/d(p0) */
        f->a0[0] = s0 * (-c);          f->a0[1] = s0 * (-sn);         f->a0[2] = s0 * (-sn * dx + c * dy);
        f->a0[3] = s1 * ( sn);         f->a0[4] = s1 * (-c);          f->a0[5] = s1 * (-c * dx - sn * dy);
        f->a0[6] = 0.0;                f->a0[7] = 0.0;                f->a0[8] = s2 * (-1.0);

        /* d(pred)/d(p1) */
        f->a1[0] = s0 * c;             f->a1[1] = s0 * sn;            f->a1[2] = 0.0;
        f->a1[3] = s1 * (-sn);         f->a1[4] = s1 * c;             f->a1[5] = 0.0;
        f->a1[6] = 0.0;                f->a1[7] = 0.0;                f->a1[8] = s2 * 1.0;

        f->b[0] = -s0 * ex;
        f->b[1] = -s1 * ey;
        f->b[2] = -s2 * et;
    } else {
        /* FAC_LANDMARK_OBS: robot-frame observation h(p, l) = R(th)^T * (l - t) */
        const SlamVar *p = &s->vars[f->v0];
        const SlamVar *l = &s->vars[f->v1];
        double c = cos(p->theta[2]);
        double sn = sin(p->theta[2]);
        double dx = l->theta[0] - p->theta[0];
        double dy = l->theta[1] - p->theta[1];

        double pred_x =  c * dx + sn * dy;
        double pred_y = -sn * dx + c * dy;
        double ex = pred_x - f->meas[0];
        double ey = pred_y - f->meas[1];

        double wx = f->sqrt_info[0] * ex;
        double wy = f->sqrt_info[1] * ey;
        double hw = huber_sqrt_weight(sqrt(wx * wx + wy * wy), f->huber_delta);

        double s0 = f->sqrt_info[0] * hw;
        double s1 = f->sqrt_info[1] * hw;

        f->rows = 2;
        f->d0 = 3;
        f->d1 = 2;

        /* d(pred)/d(p) (2x3) */
        f->a0[0] = s0 * (-c);          f->a0[1] = s0 * (-sn);         f->a0[2] = s0 * (-sn * dx + c * dy);
        f->a0[3] = s1 * ( sn);         f->a0[4] = s1 * (-c);          f->a0[5] = s1 * (-c * dx - sn * dy);

        /* d(pred)/d(l) (2x2) */
        f->a1[0] = s0 * c;             f->a1[1] = s0 * sn;
        f->a1[2] = s1 * (-sn);         f->a1[3] = s1 * c;

        f->b[0] = -s0 * ex;
        f->b[1] = -s1 * ey;
    }
    f->lin_valid = 1;
}

double slam_total_error(const ISAM2Solver *s) {
    double total = 0.0;
    for (int32_t fi = 0; fi < s->factor_count; fi++) {
        const SlamFactor *f = &s->factors[fi];
        if (f->kind == FAC_PRIOR_POSE) {
            const SlamVar *v = &s->vars[f->v0];
            double x = v->theta[0] + s->delta[v->scalar_off + 0];
            double y = v->theta[1] + s->delta[v->scalar_off + 1];
            double t = wrap_pi(v->theta[2] + s->delta[v->scalar_off + 2]);
            double ex = f->sqrt_info[0] * (x - f->meas[0]);
            double ey = f->sqrt_info[1] * (y - f->meas[1]);
            double et = f->sqrt_info[2] * wrap_pi(t - f->meas[2]);
            total += 0.5 * (ex * ex + ey * ey + et * et);
        } else if (f->kind == FAC_BETWEEN_POSE) {
            const SlamVar *p0 = &s->vars[f->v0];
            const SlamVar *p1 = &s->vars[f->v1];
            double x0 = p0->theta[0] + s->delta[p0->scalar_off + 0];
            double y0 = p0->theta[1] + s->delta[p0->scalar_off + 1];
            double t0 = wrap_pi(p0->theta[2] + s->delta[p0->scalar_off + 2]);
            double x1 = p1->theta[0] + s->delta[p1->scalar_off + 0];
            double y1 = p1->theta[1] + s->delta[p1->scalar_off + 1];
            double t1 = wrap_pi(p1->theta[2] + s->delta[p1->scalar_off + 2]);
            double c = cos(t0), sn = sin(t0);
            double dx = x1 - x0, dy = y1 - y0;
            double ex = f->sqrt_info[0] * (c * dx + sn * dy - f->meas[0]);
            double ey = f->sqrt_info[1] * (-sn * dx + c * dy - f->meas[1]);
            double et = f->sqrt_info[2] * wrap_pi(wrap_pi(t1 - t0) - f->meas[2]);
            total += 0.5 * (ex * ex + ey * ey + et * et);
        } else {
            const SlamVar *p = &s->vars[f->v0];
            const SlamVar *l = &s->vars[f->v1];
            double xp = p->theta[0] + s->delta[p->scalar_off + 0];
            double yp = p->theta[1] + s->delta[p->scalar_off + 1];
            double tp = wrap_pi(p->theta[2] + s->delta[p->scalar_off + 2]);
            double xl = l->theta[0] + s->delta[l->scalar_off + 0];
            double yl = l->theta[1] + s->delta[l->scalar_off + 1];
            double c = cos(tp), sn = sin(tp);
            double dx = xl - xp, dy = yl - yp;
            double ex = f->sqrt_info[0] * (c * dx + sn * dy - f->meas[0]);
            double ey = f->sqrt_info[1] * (-sn * dx + c * dy - f->meas[1]);
            total += 0.5 * (ex * ex + ey * ey);
        }
    }
    return total;
}

/* Wasm 3.0 Relaxed-SIMD Householder reflector update:
 * For columns c = col0 .. ncols-1, applies M[start_row:m_rows, c] -= beta * (v^T * M[:, c]) * v
 * Processing pairs of columns simultaneously with f64x2_relaxed_madd / f64x2_relaxed_nmadd! */
void relaxed_householder_apply(double *mat, int32_t stride, int32_t m_rows, int32_t start_row,
                               int32_t col0, int32_t ncols, const double *v, double beta) {
    int32_t c = col0;
    v128_t vbeta = wasm_f64x2_splat(beta);

    for (; c + 1 < ncols; c += 2) {
        v128_t dot = wasm_f64x2_splat(0.0);
        for (int32_t r = start_row; r < m_rows; r++) {
            v128_t vr = wasm_f64x2_splat(v[r - start_row]);
            v128_t mv = wasm_v128_load(&mat[r * stride + c]);
            dot = wasm_f64x2_relaxed_madd(vr, mv, dot);
        }
        v128_t scale = wasm_f64x2_mul(vbeta, dot);
        for (int32_t r = start_row; r < m_rows; r++) {
            v128_t vr = wasm_f64x2_splat(v[r - start_row]);
            double *dst = &mat[r * stride + c];
            v128_t mv = wasm_v128_load(dst);
            mv = wasm_f64x2_relaxed_nmadd(vr, scale, mv);
            wasm_v128_store(dst, mv);
        }
    }

    for (; c < ncols; c++) {
        double dot = 0.0;
        for (int32_t r = start_row; r < m_rows; r++) {
            dot += v[r - start_row] * mat[r * stride + c];
        }
        double scale = beta * dot;
        for (int32_t r = start_row; r < m_rows; r++) {
            mat[r * stride + c] -= scale * v[r - start_row];
        }
    }
}
