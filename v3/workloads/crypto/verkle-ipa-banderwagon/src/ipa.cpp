#include "ipa.hpp"
#include <string.h>

__attribute__((import_module("ipa_hints"), import_name("ipa_count_nonzero_limbs")))
extern "C" int32_t ipa_count_nonzero_limbs(const void *scalars_ptr, int32_t count);

namespace verkle {

void Transcript::init(const char *domain_sep) {
    blake3_hasher_init(&state);
    uint32_t len = (uint32_t)strlen(domain_sep);
    blake3_hasher_update(&state, &len, sizeof(len));
    blake3_hasher_update(&state, domain_sep, len);
}

void Transcript::append_bytes(const char *label, const uint8_t *data, size_t len) {
    uint32_t llen = (uint32_t)strlen(label);
    blake3_hasher_update(&state, &llen, sizeof(llen));
    blake3_hasher_update(&state, label, llen);
    uint32_t dlen = (uint32_t)len;
    blake3_hasher_update(&state, &dlen, sizeof(dlen));
    blake3_hasher_update(&state, data, len);
}

void Transcript::append_point(const char *label, const Point &p) {
    uint8_t buf[32];
    point_serialize(p, buf);
    append_bytes(label, buf, 32);
}

void Transcript::append_scalar(const char *label, const Fr &s) {
    uint8_t buf[32];
    fr_to_le_bytes(s, buf);
    append_bytes(label, buf, 32);
}

Fr Transcript::challenge_scalar(const char *label) {
    uint32_t llen = (uint32_t)strlen(label);
    blake3_hasher_update(&state, &llen, sizeof(llen));
    blake3_hasher_update(&state, label, llen);
    uint8_t out[32];
    blake3_hasher_finalize(&state, out, 32);
    // Re-seed transcript with challenge for domain separation
    blake3_hasher_init(&state);
    blake3_hasher_update(&state, "fs_step", 7);
    blake3_hasher_update(&state, out, 32);
    Fr c = fr_from_le_bytes(out);
    if (fr_is_zero(c)) c = fr_one();
    return c;
}

static Fr inner_product(const Fr *a, const Fr *b, size_t n) {
    Fr acc = fr_zero();
    for (size_t i = 0; i < n; i++) {
        acc = fr_add(acc, fr_mul(a[i], b[i]));
    }
    return acc;
}

IpaProof ipa_prove(
    const Point crs_g[DOMAIN_SIZE],
    const Point &q_pt,
    const Fr a_in[DOMAIN_SIZE],
    const Fr b_in[DOMAIN_SIZE],
    const Fr &eval_v,
    Transcript &tr
) {
    Point *G = new Point[DOMAIN_SIZE];
    Fr *a = new Fr[DOMAIN_SIZE];
    Fr *b = new Fr[DOMAIN_SIZE];
    memcpy(G, crs_g, sizeof(Point) * DOMAIN_SIZE);
    memcpy(a, a_in, sizeof(Fr) * DOMAIN_SIZE);
    memcpy(b, b_in, sizeof(Fr) * DOMAIN_SIZE);

    tr.append_scalar("ipa_v", eval_v);
    Fr w_chal = tr.challenge_scalar("ipa_w");
    Point Q = point_scalarmult(q_pt, w_chal);

    IpaProof proof;
    size_t n = DOMAIN_SIZE;
    for (size_t round = 0; round < IPA_ROUNDS; round++) {
        size_t half = n >> 1;
        Fr cl = inner_product(a + half, b, half);
        Fr cr = inner_product(a, b + half, half);

        Point L = point_msm(G, a + half, half);
        L = point_add(L, point_scalarmult(Q, cl));
        Point R = point_msm(G + half, a, half);
        R = point_add(R, point_scalarmult(Q, cr));

        proof.L[round] = L;
        proof.R[round] = R;
        tr.append_point("L", L);
        tr.append_point("R", R);

        Fr u = tr.challenge_scalar("u");
        Fr u_inv = fr_inv(u);

        for (size_t i = 0; i < half; i++) {
            a[i] = fr_add(a[i], fr_mul(u, a[i + half]));
            b[i] = fr_add(b[i], fr_mul(u_inv, b[i + half]));
            G[i] = point_add(G[i], point_scalarmult(G[i + half], u_inv));
        }
        n = half;
    }

    proof.a0 = a[0];
    delete[] G;
    delete[] a;
    delete[] b;
    return proof;
}

bool ipa_verify(
    const Point crs_g[DOMAIN_SIZE],
    const Point &q_pt,
    const Point &C,
    const Fr b_in[DOMAIN_SIZE],
    const Fr &eval_v,
    const IpaProof &proof,
    Transcript &tr
) {
    if (!point_is_on_curve(C)) return false;
    tr.append_scalar("ipa_v", eval_v);
    Fr w_chal = tr.challenge_scalar("ipa_w");
    Point Q = point_scalarmult(q_pt, w_chal);

    Fr u[IPA_ROUNDS];
    Fr u_inv[IPA_ROUNDS];
    for (size_t round = 0; round < IPA_ROUNDS; round++) {
        if (!point_is_on_curve(proof.L[round]) || !point_is_on_curve(proof.R[round])) {
            return false;
        }
        tr.append_point("L", proof.L[round]);
        tr.append_point("R", proof.R[round]);
        u[round] = tr.challenge_scalar("u");
        u_inv[round] = fr_inv(u[round]);
    }

    // Compute folded generator G_final coefficients s[0..255] via iterative Kronecker product
    Fr *s = new Fr[DOMAIN_SIZE];
    s[0] = fr_one();
    size_t cur_len = 1;
    for (int round = (int)IPA_ROUNDS - 1; round >= 0; round--) {
        Fr ui = u_inv[round];
        for (size_t i = 0; i < cur_len; i++) {
            s[i + cur_len] = fr_mul(s[i], ui);
        }
        cur_len <<= 1;
    }

    // b_final = <b_in, s>
    Fr b0 = inner_product(b_in, s, DOMAIN_SIZE);
    // g_scalars[i] = proof.a0 * s[i]
    for (size_t i = 0; i < DOMAIN_SIZE; i++) {
        s[i] = fr_mul(proof.a0, s[i]);
    }
    (void)ipa_count_nonzero_limbs(s, (int32_t)DOMAIN_SIZE);

    Point lhs = point_msm(crs_g, s, DOMAIN_SIZE);
    lhs = point_add(lhs, point_scalarmult(Q, fr_mul(proof.a0, b0)));

    Point rhs = point_add(C, point_scalarmult(Q, eval_v));
    for (size_t round = 0; round < IPA_ROUNDS; round++) {
        rhs = point_add(rhs, point_scalarmult(proof.L[round], u[round]));
        rhs = point_add(rhs, point_scalarmult(proof.R[round], u_inv[round]));
    }

    delete[] s;
    return point_eq(lhs, rhs);
}

VerkleMultiproof verkle_multiproof_prove(
    const BarycentricPrecomp &pre,
    const Point crs_g[DOMAIN_SIZE],
    const Point &q_pt,
    const Fr polys[][DOMAIN_SIZE],
    const VerkleOpening *openings,
    size_t num_openings
) {
    Transcript tr;
    tr.init("verkle_multiproof_v1");
    for (size_t i = 0; i < num_openings; i++) {
        tr.append_point("C", openings[i].commitment);
        uint8_t zb = openings[i].z_idx;
        tr.append_bytes("z", &zb, 1);
        tr.append_scalar("y", openings[i].y_val);
    }

    Fr r = tr.challenge_scalar("r");
    Fr r_pow = fr_one();
    Fr *g_poly = new Fr[DOMAIN_SIZE];
    Fr *q_tmp = new Fr[DOMAIN_SIZE];
    for (size_t k = 0; k < DOMAIN_SIZE; k++) g_poly[k] = fr_zero();

    for (size_t i = 0; i < num_openings; i++) {
        barycentric_divide_on_domain(pre, polys[i], openings[i].z_idx, q_tmp);
        for (size_t k = 0; k < DOMAIN_SIZE; k++) {
            g_poly[k] = fr_add(g_poly[k], fr_mul(r_pow, q_tmp[k]));
        }
        r_pow = fr_mul(r_pow, r);
    }

    Point D = point_msm(crs_g, g_poly, DOMAIN_SIZE);
    tr.append_point("D", D);
    Fr t = tr.challenge_scalar("t");

    // Build aggregate polynomial h(X) = sum r^i * f_i(X) / (t - z_i) - g(X)
    //Wait: E = sum r^i * C_i / (t - z_i), and y_sum = sum r^i * y_i / (t - z_i)
    // Notice E - D = sum r^i * (f_i(X) - y_i) / (t - z_i) - g(X) evaluated at t gives:
    // h(t) = sum r^i * y_i / (t - z_i) = y_sum!
    // Let's construct h_poly = sum r^i / (t - z_i) * f_i(X) - g(X), whose commitment is E - D and value at t is y_sum!
    Fr *denoms = new Fr[num_openings];
    for (size_t i = 0; i < num_openings; i++) {
        denoms[i] = fr_sub(t, fr_from_u64(openings[i].z_idx));
    }
    fr_batch_inv(denoms, num_openings);

    Fr *h_poly = new Fr[DOMAIN_SIZE];
    for (size_t k = 0; k < DOMAIN_SIZE; k++) h_poly[k] = fr_neg(g_poly[k]);

    Fr y_sum = fr_zero();
    r_pow = fr_one();
    for (size_t i = 0; i < num_openings; i++) {
        Fr w = fr_mul(r_pow, denoms[i]);
        y_sum = fr_add(y_sum, fr_mul(w, openings[i].y_val));
        for (size_t k = 0; k < DOMAIN_SIZE; k++) {
            h_poly[k] = fr_add(h_poly[k], fr_mul(w, polys[i][k]));
        }
        r_pow = fr_mul(r_pow, r);
    }

    Fr b_weights[DOMAIN_SIZE];
    barycentric_weights(pre, t, b_weights);

    VerkleMultiproof mp;
    mp.D = D;
    mp.ipa = ipa_prove(crs_g, q_pt, h_poly, b_weights, y_sum, tr);

    delete[] g_poly;
    delete[] q_tmp;
    delete[] denoms;
    delete[] h_poly;
    return mp;
}

bool verkle_multiproof_verify(
    const BarycentricPrecomp &pre,
    const Point crs_g[DOMAIN_SIZE],
    const Point &q_pt,
    const VerkleOpening *openings,
    size_t num_openings,
    const VerkleMultiproof &proof
) {
    if (!point_is_on_curve(proof.D)) return false;
    Transcript tr;
    tr.init("verkle_multiproof_v1");
    for (size_t i = 0; i < num_openings; i++) {
        if (!point_is_on_curve(openings[i].commitment)) return false;
        tr.append_point("C", openings[i].commitment);
        uint8_t zb = openings[i].z_idx;
        tr.append_bytes("z", &zb, 1);
        tr.append_scalar("y", openings[i].y_val);
    }

    Fr r = tr.challenge_scalar("r");
    tr.append_point("D", proof.D);
    Fr t = tr.challenge_scalar("t");

    // Ensure t is outside domain {0..255}
    for (size_t k = 0; k < DOMAIN_SIZE; k++) {
        if (fr_eq(t, fr_from_u64((uint64_t)k))) return false;
    }

    Fr *denoms = new Fr[num_openings];
    for (size_t i = 0; i < num_openings; i++) {
        denoms[i] = fr_sub(t, fr_from_u64(openings[i].z_idx));
    }
    fr_batch_inv(denoms, num_openings);

    Fr *c_weights = new Fr[num_openings];
    Point *c_pts = new Point[num_openings];
    Fr y_sum = fr_zero();
    Fr r_pow = fr_one();
    for (size_t i = 0; i < num_openings; i++) {
        c_weights[i] = fr_mul(r_pow, denoms[i]);
        c_pts[i] = openings[i].commitment;
        y_sum = fr_add(y_sum, fr_mul(c_weights[i], openings[i].y_val));
        r_pow = fr_mul(r_pow, r);
    }

    Point E = point_msm(c_pts, c_weights, num_openings);
    Point E_minus_D = point_sub(E, proof.D);

    Fr b_weights[DOMAIN_SIZE];
    barycentric_weights(pre, t, b_weights);

    bool ok = ipa_verify(crs_g, q_pt, E_minus_D, b_weights, y_sum, proof.ipa, tr);

    delete[] denoms;
    delete[] c_weights;
    delete[] c_pts;
    return ok;
}

} // namespace verkle
