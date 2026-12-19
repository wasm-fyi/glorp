#pragma once

#include "banderwagon.hpp"

namespace verkle {

static constexpr size_t DOMAIN_SIZE = 256;

struct BarycentricPrecomp {
    Fr a_prime_inv[DOMAIN_SIZE];
    Fr a_prime[DOMAIN_SIZE];
};

void barycentric_init(BarycentricPrecomp &pre);
void barycentric_weights(const BarycentricPrecomp &pre, const Fr &z, Fr out[DOMAIN_SIZE]);
Fr barycentric_eval_outside(const BarycentricPrecomp &pre, const Fr evals[DOMAIN_SIZE], const Fr &z);
void barycentric_divide_on_domain(const BarycentricPrecomp &pre, const Fr evals[DOMAIN_SIZE],
                                  size_t z_idx, Fr out_quot[DOMAIN_SIZE]);

} // namespace verkle
