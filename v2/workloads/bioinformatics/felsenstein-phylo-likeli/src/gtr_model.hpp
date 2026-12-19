#ifndef GTR_MODEL_HPP
#define GTR_MODEL_HPP

#include <stdint.h>
#include <wasm_simd128.h>

struct GtrParams {
    double pi[4];      // Equilibrium frequencies A, C, G, T (sum = 1)
    double rates[6];   // AC, AG, AT, CG, CT, GT exchangeabilities
    double alpha;      // Discrete-Gamma shape parameter
};

struct GtrGammaModel {
    double pi[4];
    double gamma_rates[4]; // 4-category discrete Gamma rates (mean = 1.0)
    double evals[4];       // Eigenvalues of Q
    double p_left[4][4];   // Pi^{-1/2} * U
    double p_right[4][4];  // U^T * Pi^{1/2}
};

struct TransMatrices4Cat {
    // Column-major 4x4 transition matrix per category:
    // col[c][b] holds (P[0][b], P[1][b], P[2][b], P[3][b]) for P_{a,b} = P(a -> b | t*r_c)
    //Wait: for L_parent[a] = sum_b P(a -> b) * L_child[b], we need row[a] or col[b]:
    // col[b] = (P(0->b), P(1->b), P(2->b), P(3->b)) so sum_b col[b] * L_child[b] gives L_parent!
    v128_t col[4][4];
};

bool build_gtr_gamma_model(const GtrParams& params, GtrGammaModel& out);
void compute_transition_4cat(double branch_len, const GtrGammaModel& model, TransMatrices4Cat& out);

#endif // GTR_MODEL_HPP
