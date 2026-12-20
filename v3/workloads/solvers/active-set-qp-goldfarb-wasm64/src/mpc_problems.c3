module mpc_problems;
import mem;
import goldfarb_idnani;

fn void add_box_constraints(
    goldfarb_idnani::QpProblem* p,
    uint* c_idx_ptr,
    uint var_count,
    double lb,
    double ub
) {
    uint n = p.n;
    uint ci = *c_idx_ptr;
    for (uint i = 0; i < var_count; i++) {
        // x_i >= lb
        p.c[i + ci * n] = 1.0;
        p.b[ci] = lb;
        ci++;
        // -x_i >= -ub
        p.c[i + ci * n] = -1.0;
        p.b[ci] = -ub;
        ci++;
    }
    *c_idx_ptr = ci;
}

// Problem 1: Condensed Double-Integrator Trajectory Tracking MPC (n=16, m=62)
fn void build_mpc_double_integrator(goldfarb_idnani::QpProblem* p, double ref_target, double u_max) {
    const uint H = 16; // horizon steps -> 16 control inputs u[0..15]
    uint m = 2 * H + 2 * (H - 1) + 2; // box + slew + terminal velocity/pos bounds = 64
    goldfarb_idnani::reset_problem(p, H, m, 0);

    // State x_k = [pos_k, vel_k], pos_0 = 0, vel_0 = 0, dt = 0.25
    // pos_k = sum_{j < k} ((k - j - 0.5) * dt^2) u_j, vel_k = sum_{j < k} dt * u_j
    const double DT = 0.25;
    const double Q_POS = 4.0;
    const double Q_VEL = 0.8;
    const double R_U = 0.15;

    for (uint j = 0; j < H; j++) {
        p.g[j + j * H] = R_U;
    }

    for (uint k = 1; k <= H; k++) {
        for (uint i = 0; i < k; i++) {
            double pi = ((double)(k - i) - 0.5) * DT * DT;
            double vi = DT;
            p.a[i] -= Q_POS * ref_target * pi;
            for (uint j = 0; j < k; j++) {
                double pj = ((double)(k - j) - 0.5) * DT * DT;
                double vj = DT;
                p.g[i + j * H] += Q_POS * pi * pj + Q_VEL * vi * vj;
            }
        }
    }

    uint ci = 0;
    add_box_constraints(p, &ci, H, -u_max, u_max);

    // Slew-rate |u_k - u_{k-1}| <= 0.45 * u_max
    double du_max = 0.45 * u_max;
    for (uint k = 1; k < H; k++) {
        p.c[k + ci * H] = 1.0;
        p.c[(k - 1) + ci * H] = -1.0;
        p.b[ci] = -du_max;
        ci++;

        p.c[k + ci * H] = -1.0;
        p.c[(k - 1) + ci * H] = 1.0;
        p.b[ci] = -du_max;
        ci++;
    }

    // Terminal velocity window: -0.25 <= vel_H <= 0.25
    for (uint j = 0; j < H; j++) {
        p.c[j + ci * H] = DT;
    }
    p.b[ci++] = -0.25;
    for (uint j = 0; j < H; j++) {
        p.c[j + ci * H] = -DT;
    }
    p.b[ci++] = -0.25;
    p.m = ci;
}

// Problem 2: 4-Tank MIMO Process Control QP with Equality Mass-Balance (n=24, m=56, m_eq=2)
fn void build_mimo_four_tank_qp(goldfarb_idnani::QpProblem* p, uint step) {
    const uint N = 24;
    const uint M = 56;
    goldfarb_idnani::reset_problem(p, N, M, 2);

    // Positive-definite banded + dense coupled Hessian
    for (uint i = 0; i < N; i++) {
        p.g[i + i * N] = 6.0 + 0.25 * (double)(i & 3);
        if (i + 1 < N) {
            p.g[i + (i + 1) * N] = 1.1;
            p.g[(i + 1) + i * N] = 1.1;
        }
        if (i + 4 < N) {
            p.g[i + (i + 4) * N] = -0.45;
            p.g[(i + 4) + i * N] = -0.45;
        }
        double target = 1.2 + 0.35 * (double)((i + step) % 5) - 0.8;
        p.a[i] = -6.0 * target;
    }

    uint ci = 0;
    // Equality 0: total pump flow conservation sum_{i even} x_i = 6.0
    for (uint i = 0; i < N; i += 2) p.c[i + ci * N] = 1.0;
    p.b[ci++] = 6.0;
    // Equality 1: cross-ratio balance sum_{i odd} x_i - 0.5 * sum_{i < 8} x_i = 2.0
    for (uint i = 1; i < N; i += 2) p.c[i + ci * N] = 1.0;
    for (uint i = 0; i < 8; i++) p.c[i + ci * N] -= 0.5;
    p.b[ci++] = 2.0;

    // Box bounds 0.1 <= x_i <= 1.8
    add_box_constraints(p, &ci, N, 0.1, 1.8);

    // 6 coupled polyhedral head-loss limits
    for (uint g = 0; g < 6; g++) {
        for (uint k = 0; k < 4; k++) {
            p.c[(g * 4 + k) + ci * N] = -1.0;
        }
        p.b[ci++] = -3.1;
    }
    p.m = ci;
}

// Problem 3: Regularized Portfolio / Resource Allocation QP (n=20, m=46, m_eq=1)
fn void build_allocation_qp(goldfarb_idnani::QpProblem* p, double risk_aversion) {
    const uint N = 20;
    const uint M = 46;
    goldfarb_idnani::reset_problem(p, N, M, 1);

    // Factor covariance G = D + F * F^T
    for (uint i = 0; i < N; i++) {
        p.g[i + i * N] = risk_aversion * (0.2 + 0.03 * (double)i);
        p.a[i] = -(0.04 + 0.015 * (double)((i * 7) % 11));
        for (uint j = 0; j < N; j++) {
            double f1 = 0.08 * (double)((int)(i % 5) - 2);
            double f2 = 0.08 * (double)((int)(j % 5) - 2);
            p.g[i + j * N] += risk_aversion * f1 * f2;
        }
    }

    uint ci = 0;
    // Budget equality: sum w_i = 1.0
    for (uint i = 0; i < N; i++) p.c[i + ci * N] = 1.0;
    p.b[ci++] = 1.0;

    // Long-only & max weight: 0.0 <= w_i <= 0.18
    add_box_constraints(p, &ci, N, 0.0, 0.18);

    // 5 sector caps: sum of 4 assets <= 0.42
    for (uint s = 0; s < 5; s++) {
        for (uint k = 0; k < 4; k++) {
            p.c[(s * 4 + k) + ci * N] = -1.0;
        }
        p.b[ci++] = -0.42;
    }
    p.m = ci;
}

// Problem 4: Infeasible QP (conflicting equality & box bounds) to test infeasibility detection
fn void build_infeasible_qp(goldfarb_idnani::QpProblem* p) {
    goldfarb_idnani::reset_problem(p, 4, 9, 1);
    for (uint i = 0; i < 4; i++) {
        p.g[i + i * 4] = 2.0;
        p.a[i] = -1.0;
    }
    uint ci = 0;
    // sum x_i = 10.0, while each x_i <= 1.5 -> max sum = 6.0 -> infeasible
    for (uint i = 0; i < 4; i++) p.c[i + ci * 4] = 1.0;
    p.b[ci++] = 10.0;
    add_box_constraints(p, &ci, 4, 0.0, 1.5);
    p.m = ci;
}
