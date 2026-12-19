#include "barycentric.hpp"

namespace verkle {

void barycentric_init(BarycentricPrecomp &pre) {
    Fr domain[DOMAIN_SIZE];
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        domain[i] = fr_from_u64((uint64_t)i);
    }
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        Fr prod = fr_one();
        for (size_t j = 0; j < DOMAIN_SIZE; j++) {
            if (i != j) {
                prod = fr_mul(prod, fr_sub(domain[i], domain[j]));
            }
        }
        pre.a_prime[i] = prod;
        pre.a_prime_inv[i] = prod;
    }
    fr_batch_inv(pre.a_prime_inv, DOMAIN_SIZE);
}

void barycentric_weights(const BarycentricPrecomp &pre, const Fr &z, Fr out[DOMAIN_SIZE]) {
    // Check if z is inside {0..255}
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        Fr di = fr_from_u64((uint64_t)i);
        if (fr_eq(z, di)) {
            for (size_t j = 0; j < DOMAIN_SIZE; j++) out[j] = fr_zero();
            out[i] = fr_one();
            return;
        }
    }

    Fr diffs[DOMAIN_SIZE];
    Fr a_z = fr_one();
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        diffs[i] = fr_sub(z, fr_from_u64((uint64_t)i));
        a_z = fr_mul(a_z, diffs[i]);
    }
    fr_batch_inv(diffs, DOMAIN_SIZE);
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        out[i] = fr_mul(a_z, fr_mul(pre.a_prime_inv[i], diffs[i]));
    }
}

Fr barycentric_eval_outside(const BarycentricPrecomp &pre, const Fr evals[DOMAIN_SIZE], const Fr &z) {
    Fr w[DOMAIN_SIZE];
    barycentric_weights(pre, z, w);
    Fr acc = fr_zero();
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        if (!fr_is_zero(evals[i])) {
            acc = fr_add(acc, fr_mul(evals[i], w[i]));
        }
    }
    return acc;
}

void barycentric_divide_on_domain(const BarycentricPrecomp &pre, const Fr evals[DOMAIN_SIZE],
                                  size_t z_idx, Fr out_quot[DOMAIN_SIZE]) {
    Fr y = evals[z_idx];
    Fr diffs[DOMAIN_SIZE];
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        if (i == z_idx) {
            diffs[i] = fr_one();
        } else {
            diffs[i] = fr_sub(fr_from_u64((uint64_t)i), fr_from_u64((uint64_t)z_idx));
        }
    }
    fr_batch_inv(diffs, DOMAIN_SIZE);

    Fr q_z = fr_zero();
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        if (i == z_idx) continue;
        Fr num = fr_sub(evals[i], y);
        out_quot[i] = fr_mul(num, diffs[i]);
        // q(z) = - sum_{i != z} q(i) * (A'(z) / A'(i))? Actually:
        // (f(X) - f(z)) / (X - z) at X = z is f'(z) = sum_{i != z} (f(i) - f(z)) * A'(z) / (A'(i) * (z - i))
        Fr term = fr_mul(out_quot[i], fr_mul(pre.a_prime[z_idx], pre.a_prime_inv[i]));
        q_z = fr_sub(q_z, term);
    }
    out_quot[z_idx] = q_z;
}

} // namespace verkle
