#include "cahn_hilliard.hpp"
#include "glorp_shim.h"

double CahnHilliardSolver::laplacian9(const double *f, uint32_t x, uint32_t y) const {
    const uint32_t xm = (x == 0u) ? (N - 1u) : (x - 1u);
    const uint32_t xp = (x + 1u == N) ? 0u : (x + 1u);
    const uint32_t ym = (y == 0u) ? (N - 1u) : (y - 1u);
    const uint32_t yp = (y + 1u == N) ? 0u : (y + 1u);

    const uint32_t rm = ym * N;
    const uint32_t r0 = y * N;
    const uint32_t rp = yp * N;

    const double c = f[r0 + x];
    const double card = f[r0 + xm] + f[r0 + xp] + f[rm + x] + f[rp + x];
    const double diag = f[rm + xm] + f[rm + xp] + f[rp + xm] + f[rp + xp];
    return (4.0 * card + diag - 20.0 * c) * (1.0 / 6.0);
}

bool CahnHilliardSolver::init(
    double mean_phi,
    double noise_amp,
    uint64_t seed,
    double kappa,
    double mobility,
    double dt
) {
    kappa_ = kappa;
    mobility_ = mobility;
    dt_ = dt;

    if (!phi_) {
        phi_ = (double *)glorp_malloc(GRID_LEN * sizeof(double));
        mu_ = (double *)glorp_malloc(GRID_LEN * sizeof(double));
        next_ = (double *)glorp_malloc(GRID_LEN * sizeof(double));
        if (!phi_ || !mu_ || !next_) return false;
    }

    uint64_t rng = seed;
    double sum = 0.0;
    for (uint32_t i = 0; i < GRID_LEN; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        double u = ((double)(r & 0xFFFFFFFFu) / 4294967296.0) - 0.5;
        phi_[i] = mean_phi + noise_amp * (2.0 * u);
        mu_[i] = 0.0;
        sum += phi_[i];
    }

    // Remove tiny sample-mean offset so discrete total mass matches mean_phi * N^2
    double corr = (sum / (double)GRID_LEN) - mean_phi;
    for (uint32_t i = 0; i < GRID_LEN; i++) {
        phi_[i] -= corr;
    }
    return true;
}

void CahnHilliardSolver::step(uint32_t count) {
    for (uint32_t s = 0; s < count; s++) {
        // Step 1: chemical potential mu = phi^3 - phi - kappa * Laplacian(phi)
        for (uint32_t y = 0; y < N; y++) {
            const uint32_t row = y * N;
            for (uint32_t x = 0; x < N; x++) {
                const double c = phi_[row + x];
                const double lap_phi = laplacian9(phi_, x, y);
                mu_[row + x] = c * c * c - c - kappa_ * lap_phi;
            }
        }

        // Step 2: conservative Cahn-Hilliard update phi_next = phi + dt * M * Laplacian(mu)
        const double scale = dt_ * mobility_;
        for (uint32_t y = 0; y < N; y++) {
            const uint32_t row = y * N;
            for (uint32_t x = 0; x < N; x++) {
                const double lap_mu = laplacian9(mu_, x, y);
                next_[row + x] = phi_[row + x] + scale * lap_mu;
            }
        }

        for (uint32_t i = 0; i < GRID_LEN; i++) {
            phi_[i] = next_[i];
        }
    }
}

CahnHilliardMetrics CahnHilliardSolver::compute_metrics() const {
    double mass = 0.0;
    double energy = 0.0;
    double sq_sum = 0.0;
    const double half_kappa = 0.5 * kappa_;

    for (uint32_t y = 0; y < N; y++) {
        const uint32_t yp = (y + 1u == N) ? 0u : (y + 1u);
        const uint32_t row = y * N;
        const uint32_t row_p = yp * N;
        for (uint32_t x = 0; x < N; x++) {
            const uint32_t xp = (x + 1u == N) ? 0u : (x + 1u);
            const double c = phi_[row + x];
            const double gx = phi_[row + xp] - c;
            const double gy = phi_[row_p + x] - c;
            const double well = 0.25 * (c * c - 1.0) * (c * c - 1.0);
            mass += c;
            sq_sum += c * c;
            energy += well + half_kappa * (gx * gx + gy * gy);
        }
    }

    const double mean = mass / (double)GRID_LEN;
    const double var = (sq_sum / (double)GRID_LEN) - mean * mean;
    return CahnHilliardMetrics{mass, energy, var};
}
