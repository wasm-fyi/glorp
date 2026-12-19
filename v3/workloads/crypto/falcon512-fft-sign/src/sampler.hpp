#ifndef FALCON_SAMPLER_HPP
#define FALCON_SAMPLER_HPP

#include "falcon_params.hpp"
#include "shake256.hpp"

namespace falcon {

// Sample a single integer from discrete Gaussian D_{Z, mu, sigma}
// where isigma = 1 / sigma (with SIGMA_MIN <= sigma <= SIGMA_MAX)
int64_t sampler_z(FalconPrng *rng, double mu, double isigma);

// Klein-Gentry / Ducas-Prest Fast Fourier discrete Gaussian sampling (ffSampling)
// Samples (z0, z1) in FFT domain centered near (t0, t1) using the precomputed Falcon LDL* tree.
void ff_sampling_fft(
    FalconPrng *rng,
    double *z0, double *z1,
    const double *tree,
    const double *t0, const double *t1,
    int logn, double *tmp);

} // namespace falcon

#endif // FALCON_SAMPLER_HPP
