module kelly;

extern (C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum double LN2 = 0.69314718055994530942;

double k_fabs(double x) { return x < 0.0 ? -x : x; }

double k_sqrt(double x) {
    if (x <= 0.0) return 0.0;
    double scale = 1.0;
    double m = x;
    while (m >= 2.0) { m *= 0.25; scale *= 2.0; }
    while (m < 0.5) { m *= 4.0; scale *= 0.5; }
    double g = 0.5 * (1.0 + m);
    for (int i = 0; i < 6; i++) g = 0.5 * (g + m / g);
    return g * scale;
}

double k_log(double x) {
    if (x <= 1e-15) return -34.5;
    int exp2 = 0;
    double m = x;
    while (m >= 2.0) { m *= 0.5; exp2++; }
    while (m < 1.0) { m *= 2.0; exp2--; }
    double y = (m - 1.0) / (m + 1.0);
    double y2 = y * y;
    double term = y;
    double sum = y;
    for (int k = 1; k <= 10; k++) {
        term *= y2;
        sum += term / cast(double)(2 * k + 1);
    }
    return 2.0 * sum + cast(double)exp2 * LN2;
}

double k_exp(double x) {
    if (x > 40.0) x = 40.0;
    if (x < -40.0) return 0.0;
    int k = cast(int)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 12; i++) {
        term *= r / cast(double)i;
        sum += term;
    }
    if (k > 0) {
        for (int i = 0; i < k; i++) sum *= 2.0;
    } else if (k < 0) {
        for (int i = 0; i < -k; i++) sum *= 0.5;
    }
    return sum;
}

/**
 * Exact mutually-exclusive multi-outcome Kelly solver (Smilenov / Thorp reserve threshold).
 * Given `n` outcomes with probabilities `probs[i]` and decimal odds `odds[i]`,
 * writes optimal stake fractions `fracs[i]` (sum <= 1) and returns expected log growth.
 */
double solve_mutually_exclusive_kelly(
    uint n,
    const(double)* probs,
    const(double)* odds,
    double* fracs
) {
    enum uint MAX_OUT = 16;
    if (n == 0 || n > MAX_OUT) return 0.0;

    uint[MAX_OUT] order;
    for (uint i = 0; i < n; i++) {
        order[i] = i;
        fracs[i] = 0.0;
    }

    // Sort indices by expected return p_i * o_i descending
    for (uint i = 1; i < n; i++) {
        uint key = order[i];
        double key_ev = probs[key] * odds[key];
        int j = cast(int)i - 1;
        while (j >= 0 && probs[order[j]] * odds[order[j]] < key_ev) {
            order[j + 1] = order[j];
            j--;
        }
        order[j + 1] = key;
    }

    double sum_p = 0.0;
    double sum_inv_o = 0.0;
    double reserve = 1.0;
    uint active = 0;

    for (uint k = 0; k < n; k++) {
        uint idx = order[k];
        double ev = probs[idx] * odds[idx];
        if (ev <= reserve) break;

        double next_p = sum_p + probs[idx];
        double next_inv_o = sum_inv_o + 1.0 / odds[idx];
        if (next_inv_o >= 1.0 - 1e-12) break;

        double next_res = (1.0 - next_p) / (1.0 - next_inv_o);
        if (next_res < 0.0) break;

        sum_p = next_p;
        sum_inv_o = next_inv_o;
        reserve = next_res;
        active = k + 1;
    }

    for (uint k = 0; k < active; k++) {
        uint idx = order[k];
        double f = probs[idx] - reserve / odds[idx];
        fracs[idx] = f > 0.0 ? f : 0.0;
    }

    double log_growth = 0.0;
    for (uint i = 0; i < n; i++) {
        double wealth = reserve + fracs[i] * odds[i];
        if (wealth > 1e-15) {
            log_growth += probs[i] * k_log(wealth);
        }
    }
    return log_growth;
}

enum uint MAX_ASSETS = 6;
enum uint MAX_SCEN = 64;

struct PortfolioKellyResult {
    double[MAX_ASSETS] full_fracs;
    double[MAX_ASSETS] capped_fracs;
    double full_log_growth;
    double capped_log_growth;
    double chosen_lambda;
    double tail_loss_95;
    uint newton_iters;
}

private double eval_portfolio_growth(
    uint num_assets,
    uint num_scen,
    const(double)* pi,
    const(double)* ret_mat,
    const(double)* w
) {
    double g = 0.0;
    for (uint s = 0; s < num_scen; s++) {
        double wr = 1.0;
        for (uint j = 0; j < num_assets; j++) {
            wr += w[j] * ret_mat[s * num_assets + j];
        }
        if (wr <= 0.02) return -1e9;
        g += pi[s] * k_log(wr);
    }
    return g;
}

/**
 * Solves correlated multi-asset continuous Kelly problem:
 *   max_f  sum_s pi_s * ln(1 + sum_j f_j * R[s, j])
 * using damped Newton-Raphson with Cholesky linear solve and Armijo backtracking,
 * then applies a fractional-Kelly multiplier satisfying drawdown & leverage limits.
 */
PortfolioKellyResult solve_correlated_kelly(
    uint num_assets,
    uint num_scen,
    const(double)* pi,
    const(double)* ret_mat, // [num_scen * num_assets]
    double max_leverage,
    double max_drawdown_cap,
    double max_dd_prob
) {
    PortfolioKellyResult res;
    memset(&res, 0, PortfolioKellyResult.sizeof);

    double[MAX_ASSETS] f;
    double[MAX_ASSETS] grad;
    double[MAX_ASSETS * MAX_ASSETS] neg_hess;
    double[MAX_ASSETS * MAX_ASSETS] L;
    double[MAX_ASSETS] step;
    double[MAX_ASSETS] y;

    for (uint i = 0; i < MAX_ASSETS; i++) f[i] = 0.0;

    double cur_g = eval_portfolio_growth(num_assets, num_scen, pi, ret_mat, f.ptr);

    for (uint iter = 0; iter < 32; iter++) {
        res.newton_iters = iter + 1;
        for (uint i = 0; i < num_assets; i++) {
            grad[i] = 0.0;
            for (uint j = 0; j < num_assets; j++) {
                neg_hess[i * num_assets + j] = (i == j) ? 1e-6 : 0.0;
            }
        }

        for (uint s = 0; s < num_scen; s++) {
            double wr = 1.0;
            for (uint j = 0; j < num_assets; j++) {
                wr += f[j] * ret_mat[s * num_assets + j];
            }
            double inv_wr = 1.0 / wr;
            double inv_wr2 = inv_wr * inv_wr;
            double ps = pi[s];
            for (uint i = 0; i < num_assets; i++) {
                double ri = ret_mat[s * num_assets + i];
                grad[i] += ps * ri * inv_wr;
                for (uint j = 0; j <= i; j++) {
                    double rj = ret_mat[s * num_assets + j];
                    neg_hess[i * num_assets + j] += ps * ri * rj * inv_wr2;
                }
            }
        }
        for (uint i = 0; i < num_assets; i++) {
            for (uint j = i + 1; j < num_assets; j++) {
                neg_hess[i * num_assets + j] = neg_hess[j * num_assets + i];
            }
        }

        // Cholesky factorization of SPD matrix (-H) = L * L^T
        memset(L.ptr, 0, L.sizeof);
        for (uint i = 0; i < num_assets; i++) {
            for (uint j = 0; j <= i; j++) {
                double sum = neg_hess[i * num_assets + j];
                for (uint k = 0; k < j; k++) {
                    sum -= L[i * num_assets + k] * L[j * num_assets + k];
                }
                if (i == j) {
                    if (sum < 1e-10) sum = 1e-10;
                    L[i * num_assets + j] = k_sqrt(sum);
                } else {
                    L[i * num_assets + j] = sum / L[j * num_assets + j];
                }
            }
        }

        // Forward substitution: L * y = grad
        for (uint i = 0; i < num_assets; i++) {
            double s = grad[i];
            for (uint k = 0; k < i; k++) s -= L[i * num_assets + k] * y[k];
            y[i] = s / L[i * num_assets + i];
        }
        // Backward substitution: L^T * step = y
        for (int i = cast(int)num_assets - 1; i >= 0; i--) {
            double s = y[i];
            for (uint k = cast(uint)i + 1; k < num_assets; k++) {
                s -= L[k * num_assets + i] * step[k];
            }
            step[i] = s / L[i * num_assets + i];
        }

        // Newton decrement check: g^T * step
        double lambda_sq = 0.0;
        for (uint i = 0; i < num_assets; i++) lambda_sq += grad[i] * step[i];
        if (lambda_sq < 1e-12) break;

        // Armijo backtracking line search with gross leverage projection
        double alpha = 1.0;
        double[MAX_ASSETS] cand;
        bool accepted = false;
        for (uint ls = 0; ls < 24; ls++) {
            double l1 = 0.0;
            for (uint i = 0; i < num_assets; i++) {
                cand[i] = f[i] + alpha * step[i];
                l1 += k_fabs(cand[i]);
            }
            if (l1 > max_leverage && l1 > 1e-12) {
                double scale = max_leverage / l1;
                for (uint i = 0; i < num_assets; i++) cand[i] *= scale;
            }
            double cand_g = eval_portfolio_growth(num_assets, num_scen, pi, ret_mat, cand.ptr);
            if (cand_g > cur_g + 1e-4 * alpha * lambda_sq || (l1 >= max_leverage - 1e-9 && cand_g > cur_g)) {
                for (uint i = 0; i < num_assets; i++) f[i] = cand[i];
                cur_g = cand_g;
                accepted = true;
                break;
            }
            alpha *= 0.5;
        }
        if (!accepted) break;
    }

    for (uint i = 0; i < num_assets; i++) res.full_fracs[i] = f[i];
    res.full_log_growth = cur_g;

    // Fractional-Kelly drawdown risk limit:
    // For continuous log-utility diffusion, P(max drawdown >= D) <= (1 - D)^(2/lambda - 1).
    // Test candidate fractions lambda in {1.0, 0.75, 0.50, 0.35, 0.25, 0.15} plus scenario 5%-tail loss.
    double[6] lambdas = [1.0, 0.75, 0.50, 0.35, 0.25, 0.15];
    res.chosen_lambda = 0.15;

    for (uint li = 0; li < 6; li++) {
        double lam = lambdas[li];
        // Continuous drawdown crossing probability bound: (1 - D)^(2/lam - 1)
        double exp_val = (2.0 / lam - 1.0) * k_log(1.0 - max_drawdown_cap);
        double dd_prob = k_exp(exp_val);

        // Empirical worst 5% scenario return under scaled portfolio
        double worst = 0.0;
        for (uint s = 0; s < num_scen; s++) {
            double pr = 0.0;
            for (uint j = 0; j < num_assets; j++) {
                pr += lam * f[j] * ret_mat[s * num_assets + j];
            }
            if (pr < worst) worst = pr;
        }

        if (dd_prob <= max_dd_prob && -worst <= max_drawdown_cap * 1.15) {
            res.chosen_lambda = lam;
            res.tail_loss_95 = -worst;
            break;
        }
        if (li == 5) {
            res.tail_loss_95 = -worst;
        }
    }

    for (uint i = 0; i < num_assets; i++) {
        res.capped_fracs[i] = res.chosen_lambda * f[i];
    }
    res.capped_log_growth = eval_portfolio_growth(num_assets, num_scen, pi, ret_mat, res.capped_fracs.ptr);
    return res;
}
