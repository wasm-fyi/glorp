#ifndef NESTED_SAMPLING_ELLIPSOID_HPP
#define NESTED_SAMPLING_ELLIPSOID_HPP

#include "linalg.hpp"
#include "prng.hpp"

namespace ns {

struct Ellipsoid {
    int dim;
    int count;
    double center[MAX_DIM];
    double cov[MAX_DIM * MAX_DIM];
    double L[MAX_DIM * MAX_DIM];
    double radius_sq;   // Enlarged Mahalanobis radius^2
    double radius;      // sqrt(radius_sq)
    double log_volume;
    double volume;
    double min_expected_vol;

    bool contains(const double* x) const;
    void sample_uniform(Rng& rng, double* out) const;
};

static constexpr int MAX_ELLIPSOIDS = 16;

struct MultiEllipsoidPool {
    int dim;
    int num_ellipsoids;
    Ellipsoid ellipsoids[MAX_ELLIPSOIDS];
    double total_volume;
    double enlarge_factor;

    // Builds an optimal bounding multi-ellipsoid decomposition (Feroz & Hobson 2008)
    // enclosing all n live points and respecting expected prior volume min_vol.
    void build(int d, int n, const double* pts, double expected_prior_vol, double enlarge);

    // Samples uniformly from the union of bounding ellipsoids (with overlap correction).
    bool sample_union(Rng& rng, double* out) const;

    int count_enclosing(const double* x) const;
};

} // namespace ns

#endif
