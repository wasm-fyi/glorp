#ifndef FALCON_NTRU_KEYGEN_HPP
#define FALCON_NTRU_KEYGEN_HPP

#include "falcon_params.hpp"
#include "shake256.hpp"

namespace falcon {

// Negacyclic NTT mod q = 12289 over Z_q[x]/(x^512 + 1)
void ntt_init_tables();
void ntt_fwd(uint16_t *a);
void ntt_inv(uint16_t *a);
void poly_mul_ntt(uint16_t *dst, const uint16_t *a, const uint16_t *b);
bool poly_inv_ntt(uint16_t *inv_a, const uint16_t *a);

// Verify the exact NTRU polynomial equation f*G - g*F == q in Z[x]/(x^512 + 1)
bool verify_ntru_equation(const int8_t *f, const int8_t *g,
                          const int8_t *F, const int8_t *G);

// Generate a complete Falcon-512 NTRU keypair (f, g, F, G, h) from SHAKE256 seed
// using the recursive field-norm NTRUSolve tower + FFT Babai reduction.
bool falcon_keygen(SecretKey *sk, Shake256Ctx *seed_ctx);

} // namespace falcon

#endif // FALCON_NTRU_KEYGEN_HPP
