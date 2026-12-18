#include "gf256.hpp"

namespace rs {

GF256::GF256() : exp{}, log{} {
    uint16_t x = 1;
    for (size_t i = 0; i < 255; ++i) {
        exp[i] = static_cast<uint8_t>(x);
        log[x] = static_cast<uint8_t>(i);
        x <<= 1;
        if (x & 0x100U) {
            x ^= kPrimPoly;
        }
    }
    for (size_t i = 255; i < 512; ++i) {
        exp[i] = exp[i - 255];
    }
}

void Poly::trim() {
    while (len > 1 && c[len - 1] == 0) {
        --len;
    }
}

Poly poly_mul(const GF256 &gf, const Poly &a, const Poly &b, size_t max_len) {
    Poly res;
    if (a.len == 0 || b.len == 0) {
        return res;
    }
    size_t out_len = a.len + b.len - 1;
    if (out_len > max_len) out_len = max_len;
    if (out_len > kMaxPoly) out_len = kMaxPoly;
    res.len = out_len;

    for (size_t i = 0; i < a.len && i < out_len; ++i) {
        uint8_t ca = a.c[i];
        if (ca == 0) continue;
        for (size_t j = 0; j < b.len && (i + j) < out_len; ++j) {
            res.c[i + j] ^= gf.mul(ca, b.c[j]);
        }
    }
    return res;
}

uint8_t poly_eval(const GF256 &gf, const Poly &p, uint8_t x) {
    uint8_t y = 0;
    for (size_t i = p.len; i > 0; --i) {
        y = gf.mul(y, x) ^ p.c[i - 1];
    }
    return y;
}

Poly poly_formal_derivative(const Poly &p) {
    Poly d;
    if (p.len <= 1) {
        d.len = 1;
        d.c[0] = 0;
        return d;
    }
    d.len = p.len - 1;
    for (size_t i = 1; i < p.len; ++i) {
        d.c[i - 1] = (i & 1U) ? p.c[i] : 0;
    }
    d.trim();
    return d;
}

}  // namespace rs
