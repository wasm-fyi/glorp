#include "berlekamp.hpp"

namespace rs {

void compute_syndromes(const GF256 &gf, const uint8_t codeword[kCodewordBytes],
                       uint8_t syndromes[kParityBytes], bool &all_zero) {
    uint8_t acc_or = 0;
    for (size_t j = 0; j < kParityBytes; ++j) {
        uint8_t aj = gf.exp[j];
        uint8_t val = 0;
        for (size_t i = 0; i < kCodewordBytes; ++i) {
            val = gf.mul(val, aj) ^ codeword[i];
        }
        syndromes[j] = val;
        acc_or |= val;
    }
    all_zero = (acc_or == 0);
}

DecodeResult decode_berlekamp_massey(const GF256 &gf,
                                     uint8_t codeword[kCodewordBytes],
                                     const uint8_t *erasure_positions,
                                     size_t num_erasures) {
    DecodeResult res{false, 0, 0, 0};
    if (num_erasures > kParityBytes) {
        return res;
    }

    uint8_t syn_arr[kParityBytes];
    bool all_zero = false;
    compute_syndromes(gf, codeword, syn_arr, all_zero);
    if (all_zero) {
        res.ok = true;
        return res;
    }

    Poly syn;
    syn.len = kParityBytes;
    for (size_t j = 0; j < kParityBytes; ++j) {
        syn.c[j] = syn_arr[j];
    }

    // Build erasure locator Lambda_e(x) = prod (1 + alpha^(254 - pos) * x)
    Poly lam_e(1);
    for (size_t k = 0; k < num_erasures; ++k) {
        uint8_t pos = erasure_positions[k];
        if (pos >= kCodewordBytes) {
            return res;
        }
        Poly term;
        term.len = 2;
        term.c[0] = 1;
        term.c[1] = gf.exp[254U - pos];
        lam_e = poly_mul(gf, lam_e, term, kParityBytes + 1);
    }

    // Forney modified syndromes T(x) = S(x) * Lambda_e(x) mod x^32
    Poly forney_syn = poly_mul(gf, syn, lam_e, kParityBytes);
    forney_syn.len = kParityBytes;

    // Standard Berlekamp-Massey on Forney syndromes T[num_erasures .. 31]
    Poly lam_err(1);
    Poly B(1);
    size_t L = 0;
    uint8_t b = 1;
    size_t m = 1;

    for (size_t k = 0; k < kParityBytes - num_erasures; ++k) {
        size_t n = k + num_erasures;
        uint8_t d = forney_syn.c[n];
        for (size_t i = 1; i <= L && i < lam_err.len; ++i) {
            d ^= gf.mul(lam_err.c[i], forney_syn.c[n - i]);
        }

        if (d == 0) {
            ++m;
        } else {
            Poly T = lam_err;
            uint8_t coef = gf.div(d, b);
            size_t need = B.len + m;
            if (need > kMaxPoly) return res;
            if (lam_err.len < need) {
                for (size_t i = lam_err.len; i < need; ++i) lam_err.c[i] = 0;
                lam_err.len = need;
            }
            for (size_t i = 0; i < B.len; ++i) {
                lam_err.c[i + m] ^= gf.mul(coef, B.c[i]);
            }
            if (2U * L <= k) {
                L = k + 1U - L;
                B = T;
                b = d;
                m = 1;
            } else {
                ++m;
            }
        }
    }

    lam_err.trim();
    if (lam_err.degree() != L) {
        return res;
    }

    Poly lam = poly_mul(gf, lam_e, lam_err, kParityBytes + 1);
    lam.trim();
    size_t deg = lam.degree();
    if (deg == 0 || deg > kParityBytes) {
        return res;
    }

    // Chien search across all 255 codeword positions
    uint8_t root_pos[kParityBytes];
    size_t root_count = 0;
    for (size_t pos = 0; pos < kCodewordBytes; ++pos) {
        uint8_t x_inv = gf.exp[(pos + 1U) % 255U];
        if (poly_eval(gf, lam, x_inv) == 0) {
            if (root_count >= kParityBytes) return res;
            root_pos[root_count++] = static_cast<uint8_t>(pos);
        }
    }
    if (root_count != deg) {
        return res;
    }

    // Forney error magnitude evaluation: Omega(x) = (S(x) * Lambda(x)) mod x^32
    Poly omega = poly_mul(gf, syn, lam, kParityBytes);
    Poly lam_prime = poly_formal_derivative(lam);

    uint8_t candidate[kCodewordBytes];
    for (size_t i = 0; i < kCodewordBytes; ++i) {
        candidate[i] = codeword[i];
    }

    for (size_t r = 0; r < root_count; ++r) {
        uint8_t pos = root_pos[r];
        uint8_t Xk = gf.exp[254U - pos];
        uint8_t x_inv = gf.exp[(pos + 1U) % 255U];
        uint8_t num = gf.mul(Xk, poly_eval(gf, omega, x_inv));
        uint8_t den = poly_eval(gf, lam_prime, x_inv);
        if (den == 0) {
            return res;
        }
        candidate[pos] ^= gf.div(num, den);
    }

    // Verify all syndromes vanish after correction
    uint8_t check_syn[kParityBytes];
    bool clean = false;
    compute_syndromes(gf, candidate, check_syn, clean);
    if (!clean) {
        return res;
    }

    for (size_t i = 0; i < kCodewordBytes; ++i) {
        codeword[i] = candidate[i];
    }

    res.ok = true;
    res.erasures_applied = static_cast<uint8_t>(num_erasures);
    res.errors_corrected = static_cast<uint8_t>(root_count >= num_erasures ? root_count - num_erasures : 0);
    res.locator_degree = static_cast<uint8_t>(deg);
    return res;
}

}  // namespace rs
