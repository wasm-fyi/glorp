#ifndef CAHN_HILLIARD_HPP
#define CAHN_HILLIARD_HPP

#include <stdint.h>

struct CahnHilliardMetrics {
    double total_mass;
    double free_energy;
    double order_variance;
};

class CahnHilliardSolver {
public:
    static constexpr uint32_t N = 64;
    static constexpr uint32_t GRID_LEN = N * N;

    bool init(double mean_phi, double noise_amp, uint64_t seed, double kappa, double mobility, double dt);
    void step(uint32_t count);
    CahnHilliardMetrics compute_metrics() const;

    const double *phi() const { return phi_; }
    const double *mu() const { return mu_; }

private:
    double laplacian9(const double *f, uint32_t x, uint32_t y) const;

    double *phi_ = nullptr;
    double *mu_ = nullptr;
    double *next_ = nullptr;
    double kappa_ = 1.2;
    double mobility_ = 1.0;
    double dt_ = 0.025;
};

#endif
