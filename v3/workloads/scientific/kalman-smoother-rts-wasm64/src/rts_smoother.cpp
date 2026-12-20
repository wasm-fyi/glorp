#include "rts_smoother.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void *p) noexcept { glorp_free(p); }

static inline uint64_t mix_f64(uint64_t h, double x) {
    int64_t q = (int64_t)(x * 1e6 + (x >= 0.0 ? 0.5 : -0.5));
    h = glorp_fnv1a64_u64(h, (uint64_t)q);
    if (x == 0.0) return glorp_fnv1a64_u64(h, 0ULL);
    union { double d; uint64_t u; } u;
    u.d = x;
    return glorp_fnv1a64_u64(h, u.u);
}

static double deterministic_normal(uint64_t *rng) {
    uint64_t u1_i = (glorp_splitmix64(rng) >> 11) + 1ULL;
    uint64_t u2_i = glorp_splitmix64(rng) >> 11;
    double u1 = (double)u1_i * (1.0 / 9007199254740993.0);
    double u2 = (double)u2_i * (1.0 / 9007199254740992.0);
    return sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI * u2);
}

template <int NX, int NZ>
static bool rts_backward_pass(RtsStepHistory<NX, NZ> *hist, int n_steps, double *max_trace_viol) {
    hist[n_steps - 1].x_smooth = hist[n_steps - 1].x_filt;
    hist[n_steps - 1].P_smooth = hist[n_steps - 1].P_filt;

    double max_viol = 0.0;
    for (int k = n_steps - 2; k >= 0; --k) {
        const Mat<NX, NX> &P_next_pred = hist[k + 1].P_pred;
        Mat<NX, NX> L_pred;
        if (!cholesky_factor(P_next_pred, L_pred)) return false;

        /* G_k = P_{k|k} F_k^T P_{k+1|k}^{-1} => G_k^T = P_{k+1|k}^{-1} F_k P_{k|k} */
        Mat<NX, NX> rhs_T = matmul(hist[k].F_next, hist[k].P_filt);
        Mat<NX, NX> G_T = cholesky_solve_mat<NX, NX>(L_pred, rhs_T);
        Mat<NX, NX> G = G_T.transpose();

        Mat<NX, 1> dx = hist[k + 1].x_smooth - hist[k + 1].x_pred;
        hist[k].x_smooth = hist[k].x_filt + matmul(G, dx);

        Mat<NX, NX> dP = hist[k + 1].P_smooth - P_next_pred;
        hist[k].P_smooth = hist[k].P_filt + matmul(matmul(G, dP), G_T);
        hist[k].P_smooth.symmetrize();

        double viol = hist[k].P_smooth.trace() - hist[k].P_filt.trace();
        if (viol > max_viol) max_viol = viol;
    }
    *max_trace_viol = max_viol;
    return true;
}

/* Scenario 1: 6-state 3D (x, y, z, vx, vy, vz) constant-velocity + maneuver tracking
 * with position measurements (3D) and radar blackout intervals */
RtsMetrics run_3d_ca_tracking_scenario(uint64_t *hash_io) {
    constexpr int NX = 6;
    constexpr int NZ = 3;
    constexpr int N_STEPS = 180;
    const double dt = 0.08;

    auto *hist = new RtsStepHistory<NX, NZ>[N_STEPS];
    auto *x_true = new Mat<NX, 1>[N_STEPS];

    Mat<NX, NX> F = Mat<NX, NX>::eye();
    for (int i = 0; i < 3; ++i) F(i, i + 3) = dt;

    /* Continuous white-noise acceleration process covariance Q */
    const double q_acc = 1.6;
    double dt2 = dt * dt, dt3 = dt2 * dt, dt4 = dt3 * dt;
    Mat<NX, NX> Q = Mat<NX, NX>::zero();
    for (int i = 0; i < 3; ++i) {
        Q(i, i) = 0.25 * dt4 * q_acc;
        Q(i, i + 3) = 0.5 * dt3 * q_acc;
        Q(i + 3, i) = 0.5 * dt3 * q_acc;
        Q(i + 3, i + 3) = dt2 * q_acc;
    }

    Mat<NZ, NX> H = Mat<NZ, NX>::zero();
    for (int i = 0; i < 3; ++i) H(i, i) = 1.0;

    Mat<NZ, NZ> R = Mat<NZ, NZ>::zero();
    R(0, 0) = 0.35 * 0.35;
    R(1, 1) = 0.40 * 0.40;
    R(2, 2) = 0.45 * 0.45;

    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    Mat<NX, 1> xt = Mat<NX, 1>::zero();
    xt(0, 0) = 2.0; xt(1, 0) = -1.5; xt(2, 0) = 0.8;
    xt(3, 0) = 3.2; xt(4, 0) = 1.8;  xt(5, 0) = -0.9;

    Mat<NX, 1> x_est = xt;
    x_est(0, 0) += 0.5;
    x_est(1, 0) -= 0.4;
    Mat<NX, NX> P_est = Mat<NX, NX>::eye();
    for (int i = 0; i < 3; ++i) { P_est(i, i) = 1.5; P_est(i + 3, i + 3) = 2.0; }

    double loglik = 0.0;
    for (int k = 0; k < N_STEPS; ++k) {
        double t = k * dt;
        /* True state advances with smooth sinusoidal maneuver + process noise */
        if (k > 0) {
            xt = matmul(F, xt);
            xt(3, 0) += 0.22 * sin(0.7 * t) * dt + 0.05 * deterministic_normal(&rng);
            xt(4, 0) += 0.18 * cos(0.5 * t) * dt + 0.05 * deterministic_normal(&rng);
            xt(5, 0) -= 0.14 * sin(0.9 * t) * dt + 0.05 * deterministic_normal(&rng);
            for (int i = 0; i < 3; ++i) xt(i, 0) += 0.5 * dt * (xt(i + 3, 0) - 0.0);
        }
        x_true[k] = xt;

        /* Kalman Predict */
        Mat<NX, 1> x_pred = (k == 0) ? x_est : matmul(F, x_est);
        Mat<NX, NX> P_pred = (k == 0) ? P_est : (matmul(matmul(F, P_est), F.transpose()) + Q);
        P_pred.symmetrize();

        hist[k].x_pred = x_pred;
        hist[k].P_pred = P_pred;
        hist[k].F_next = F;

        bool blackout = (k >= 55 && k <= 72) || (k >= 118 && k <= 132);
        if (!blackout) {
            Mat<NZ, 1> z;
            z(0, 0) = xt(0, 0) + 0.35 * deterministic_normal(&rng);
            z(1, 0) = xt(1, 0) + 0.40 * deterministic_normal(&rng);
            z(2, 0) = xt(2, 0) + 0.45 * deterministic_normal(&rng);

            Mat<NZ, 1> innov = z - matmul(H, x_pred);
            Mat<NX, NZ> Ht = H.transpose();
            Mat<NZ, NZ> S = matmul(matmul(H, P_pred), Ht) + R;
            S.symmetrize();

            Mat<NZ, NZ> L_S;
            double log_det_S = 0.0;
            cholesky_factor(S, L_S, &log_det_S);

            /* K = P_pred H^T S^{-1} => K^T = S^{-1} H P_pred */
            Mat<NZ, NX> K_T = cholesky_solve_mat<NZ, NX>(L_S, matmul(H, P_pred));
            Mat<NX, NZ> K = K_T.transpose();

            Mat<NZ, 1> Sinv_nu = cholesky_solve_mat<NZ, 1>(L_S, innov);
            double nis = matmul(innov.transpose(), Sinv_nu)(0, 0);
            loglik += -0.5 * (NZ * log(2.0 * M_PI) + log_det_S + nis);

            x_est = x_pred + matmul(K, innov);
            Mat<NX, NX> I_KH = Mat<NX, NX>::eye() - matmul(K, H);
            P_est = matmul(matmul(I_KH, P_pred), I_KH.transpose()) + matmul(matmul(K, R), K_T);
            P_est.symmetrize();
        } else {
            x_est = x_pred;
            P_est = P_pred;
        }

        hist[k].x_filt = x_est;
        hist[k].P_filt = P_est;
    }

    double max_viol = 0.0;
    if (!rts_backward_pass(hist, N_STEPS, &max_viol)) {
        delete[] hist;
        delete[] x_true;
        return {0.0, 1e9, 1e9, 1e9, -1};
    }

    double filt_sq = 0.0;
    double smooth_sq = 0.0;
    for (int k = 0; k < N_STEPS; ++k) {
        for (int i = 0; i < 3; ++i) {
            double ef = hist[k].x_filt(i, 0) - x_true[k](i, 0);
            double es = hist[k].x_smooth(i, 0) - x_true[k](i, 0);
            filt_sq += ef * ef;
            smooth_sq += es * es;
        }
        *hash_io = mix_f64(*hash_io, hist[k].x_smooth(0, 0));
        *hash_io = mix_f64(*hash_io, hist[k].x_smooth(1, 0));
        *hash_io = mix_f64(*hash_io, hist[k].P_smooth.trace());
    }

    delete[] hist;
    delete[] x_true;

    return {
        loglik,
        sqrt(filt_sq / (double)(N_STEPS * 3)),
        sqrt(smooth_sq / (double)(N_STEPS * 3)),
        max_viol,
        N_STEPS
    };
}

/* Scenario 2: 4-state time-varying coupled damped harmonic oscillator */
RtsMetrics run_coupled_oscillator_scenario(uint64_t *hash_io) {
    constexpr int NX = 4;
    constexpr int NZ = 2;
    constexpr int N_STEPS = 200;
    const double dt = 0.05;

    auto *hist = new RtsStepHistory<NX, NZ>[N_STEPS];
    auto *x_true = new Mat<NX, 1>[N_STEPS];

    Mat<NX, NX> Q = Mat<NX, NX>::zero();
    Q(0, 0) = 1e-4; Q(1, 1) = 8e-3;
    Q(2, 2) = 1e-4; Q(3, 3) = 8e-3;

    Mat<NZ, NX> H = Mat<NZ, NX>::zero();
    H(0, 0) = 1.0;
    H(1, 2) = 1.0;

    Mat<NZ, NZ> R = Mat<NZ, NZ>::zero();
    R(0, 0) = 0.12 * 0.12;
    R(1, 1) = 0.12 * 0.12;

    uint64_t rng = 0xCAFEBABE12345678ULL;
    Mat<NX, 1> xt = Mat<NX, 1>::zero();
    xt(0, 0) = 1.5; xt(1, 0) = 0.2;
    xt(2, 0) = -1.1; xt(3, 0) = 0.8;

    Mat<NX, 1> x_est = Mat<NX, 1>::zero();
    Mat<NX, NX> P_est = Mat<NX, NX>::eye();
    for (int i = 0; i < NX; ++i) P_est(i, i) = 2.0;

    double loglik = 0.0;
    for (int k = 0; k < N_STEPS; ++k) {
        double t = k * dt;
        double k1_spr = 2.2 + 0.4 * sin(0.5 * t);
        double k2_spr = 1.8 + 0.3 * cos(0.4 * t);
        double kc = 0.65;
        double damp = 0.18;

        Mat<NX, NX> F = Mat<NX, NX>::eye();
        F(0, 1) = dt;
        F(1, 0) = -(k1_spr + kc) * dt;
        F(1, 1) = 1.0 - damp * dt;
        F(1, 2) = kc * dt;

        F(2, 3) = dt;
        F(3, 0) = kc * dt;
        F(3, 2) = -(k2_spr + kc) * dt;
        F(3, 3) = 1.0 - damp * dt;

        if (k > 0) {
            xt = matmul(hist[k - 1].F_next, xt);
            xt(1, 0) += 0.08 * deterministic_normal(&rng);
            xt(3, 0) += 0.08 * deterministic_normal(&rng);
        }
        x_true[k] = xt;

        Mat<NX, 1> x_pred = (k == 0) ? x_est : matmul(hist[k - 1].F_next, x_est);
        Mat<NX, NX> P_pred = (k == 0) ? P_est : (matmul(matmul(hist[k - 1].F_next, P_est), hist[k - 1].F_next.transpose()) + Q);
        P_pred.symmetrize();

        hist[k].x_pred = x_pred;
        hist[k].P_pred = P_pred;
        hist[k].F_next = F;

        bool drop = (k % 9 == 4) || (k >= 90 && k <= 102);
        if (!drop) {
            Mat<NZ, 1> z;
            z(0, 0) = xt(0, 0) + 0.12 * deterministic_normal(&rng);
            z(1, 0) = xt(2, 0) + 0.12 * deterministic_normal(&rng);

            Mat<NZ, 1> innov = z - matmul(H, x_pred);
            Mat<NX, NZ> Ht = H.transpose();
            Mat<NZ, NZ> S = matmul(matmul(H, P_pred), Ht) + R;
            S.symmetrize();

            Mat<NZ, NZ> L_S;
            double log_det_S = 0.0;
            cholesky_factor(S, L_S, &log_det_S);

            Mat<NZ, NX> K_T = cholesky_solve_mat<NZ, NX>(L_S, matmul(H, P_pred));
            Mat<NX, NZ> K = K_T.transpose();

            Mat<NZ, 1> Sinv_nu = cholesky_solve_mat<NZ, 1>(L_S, innov);
            double nis = matmul(innov.transpose(), Sinv_nu)(0, 0);
            loglik += -0.5 * (NZ * log(2.0 * M_PI) + log_det_S + nis);

            x_est = x_pred + matmul(K, innov);
            Mat<NX, NX> I_KH = Mat<NX, NX>::eye() - matmul(K, H);
            P_est = matmul(matmul(I_KH, P_pred), I_KH.transpose()) + matmul(matmul(K, R), K_T);
            P_est.symmetrize();
        } else {
            x_est = x_pred;
            P_est = P_pred;
        }

        hist[k].x_filt = x_est;
        hist[k].P_filt = P_est;
    }

    double max_viol = 0.0;
    if (!rts_backward_pass(hist, N_STEPS, &max_viol)) {
        delete[] hist;
        delete[] x_true;
        return {0.0, 1e9, 1e9, 1e9, -1};
    }

    double filt_sq = 0.0;
    double smooth_sq = 0.0;
    for (int k = 0; k < N_STEPS; ++k) {
        for (int i = 0; i < NX; ++i) {
            double ef = hist[k].x_filt(i, 0) - x_true[k](i, 0);
            double es = hist[k].x_smooth(i, 0) - x_true[k](i, 0);
            filt_sq += ef * ef;
            smooth_sq += es * es;
        }
        *hash_io = mix_f64(*hash_io, hist[k].x_smooth(0, 0));
        *hash_io = mix_f64(*hash_io, hist[k].x_smooth(2, 0));
        *hash_io = mix_f64(*hash_io, hist[k].P_smooth.trace());
    }

    delete[] hist;
    delete[] x_true;

    return {
        loglik,
        sqrt(filt_sq / (double)(N_STEPS * NX)),
        sqrt(smooth_sq / (double)(N_STEPS * NX)),
        max_viol,
        N_STEPS
    };
}
