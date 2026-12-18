#ifndef GLORP_GF256_HPP
#define GLORP_GF256_HPP

#include <stddef.h>
#include <stdint.h>

namespace rs {

static constexpr uint16_t kPrimPoly = 0x11D;
static constexpr size_t kMaxPoly = 65;

struct GF256 {
    uint8_t exp[512];
    uint8_t log[256];

    GF256();

    uint8_t mul(uint8_t a, uint8_t b) const {
        if (a == 0 || b == 0) return 0;
        return exp[static_cast<size_t>(log[a]) + static_cast<size_t>(log[b])];
    }

    uint8_t div(uint8_t a, uint8_t b) const {
        if (a == 0 || b == 0) return 0;
        return exp[static_cast<size_t>(log[a]) + 255U - static_cast<size_t>(log[b])];
    }

    uint8_t inv(uint8_t a) const {
        if (a == 0) return 0;
        return exp[255U - static_cast<size_t>(log[a])];
    }

    uint8_t pow_alpha(size_t e) const {
        return exp[e % 255U];
    }
};

struct Poly {
    uint8_t c[kMaxPoly];
    size_t len;

    Poly() : c{}, len(0) {}
    explicit Poly(uint8_t c0) : c{}, len(1) { c[0] = c0; }

    void trim();
    size_t degree() const { return len > 0 ? len - 1 : 0; }
};

Poly poly_mul(const GF256 &gf, const Poly &a, const Poly &b, size_t max_len = kMaxPoly);
uint8_t poly_eval(const GF256 &gf, const Poly &p, uint8_t x);
Poly poly_formal_derivative(const Poly &p);

}  // namespace rs

#endif
