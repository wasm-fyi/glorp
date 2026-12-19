#pragma once

#include <stdint.h>
#include <stddef.h>

namespace verkle {

// 256-bit element in Montgomery representation (4 x 64-bit limbs, little-endian)
struct Fp {
    uint64_t v[4];
};

struct Fr {
    uint64_t v[4];
};

// Base field F_p (BLS12-381 scalar field)
Fp fp_zero();
Fp fp_one();
Fp fp_from_u64(uint64_t x);
Fp fp_from_raw(const uint64_t raw[4]);
void fp_to_raw(const Fp &a, uint64_t out[4]);
bool fp_eq(const Fp &a, const Fp &b);
bool fp_is_zero(const Fp &a);
Fp fp_add(const Fp &a, const Fp &b);
Fp fp_sub(const Fp &a, const Fp &b);
Fp fp_neg(const Fp &a);
Fp fp_mul(const Fp &a, const Fp &b);
Fp fp_sq(const Fp &a);
Fp fp_inv(const Fp &a);
Fp fp_pow(const Fp &a, const uint64_t exp[4]);
Fp fp_cmov(const Fp &a, const Fp &b, bool take_b);

// Scalar field F_r (Bandersnatch prime subgroup order)
Fr fr_zero();
Fr fr_one();
Fr fr_from_u64(uint64_t x);
Fr fr_from_le_bytes(const uint8_t bytes[32]);
void fr_to_le_bytes(const Fr &a, uint8_t out[32]);
bool fr_eq(const Fr &a, const Fr &b);
bool fr_is_zero(const Fr &a);
Fr fr_add(const Fr &a, const Fr &b);
Fr fr_sub(const Fr &a, const Fr &b);
Fr fr_neg(const Fr &a);
Fr fr_mul(const Fr &a, const Fr &b);
Fr fr_sq(const Fr &a);
Fr fr_inv(const Fr &a);
void fr_batch_inv(Fr *elems, size_t n);

// Banderwagon extended twisted Edwards point (a = -5, d = P_D)
struct Point {
    Fp X;
    Fp Y;
    Fp Z;
    Fp T;
};

Point point_identity();
Point point_generator();
Point point_cmov(const Point &a, const Point &b, bool take_b);
Point point_neg(const Point &p);
Point point_dbl(const Point &p);
Point point_add(const Point &p, const Point &q);
Point point_sub(const Point &p, const Point &q);
Point point_scalarmult(const Point &p, const Fr &s);
Point point_msm(const Point *pts, const Fr *scalars, size_t n);
bool point_is_on_curve(const Point &p);
bool point_eq(const Point &p, const Point &q);
Fp point_map_to_field(const Point &p);
void point_serialize(const Point &p, uint8_t out[32]);
bool point_deserialize(const uint8_t in[32], Point &out);

// Derive `n` deterministic CRS generator points G_0..G_{n-1}
void derive_crs_generators(Point *out, size_t n, Point &q_out);

} // namespace verkle
