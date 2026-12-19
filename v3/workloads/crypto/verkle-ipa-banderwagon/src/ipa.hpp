#pragma once

#include "banderwagon.hpp"
#include "barycentric.hpp"
#include "blake3.h"

namespace verkle {

static constexpr size_t IPA_ROUNDS = 8; // log2(256)

struct Transcript {
    blake3_hasher state;
    void init(const char *domain_sep);
    void append_bytes(const char *label, const uint8_t *data, size_t len);
    void append_point(const char *label, const Point &p);
    void append_scalar(const char *label, const Fr &s);
    Fr challenge_scalar(const char *label);
};

struct IpaProof {
    Point L[IPA_ROUNDS];
    Point R[IPA_ROUNDS];
    Fr a0;
};

struct VerkleOpening {
    Point commitment;
    uint8_t z_idx;
    Fr y_val;
};

struct VerkleMultiproof {
    Point D;
    IpaProof ipa;
};

IpaProof ipa_prove(
    const Point crs_g[DOMAIN_SIZE],
    const Point &q_pt,
    const Fr a_in[DOMAIN_SIZE],
    const Fr b_in[DOMAIN_SIZE],
    const Fr &eval_v,
    Transcript &tr
);

bool ipa_verify(
    const Point crs_g[DOMAIN_SIZE],
    const Point &q_pt,
    const Point &C,
    const Fr b_in[DOMAIN_SIZE],
    const Fr &eval_v,
    const IpaProof &proof,
    Transcript &tr
);

VerkleMultiproof verkle_multiproof_prove(
    const BarycentricPrecomp &pre,
    const Point crs_g[DOMAIN_SIZE],
    const Point &q_pt,
    const Fr polys[][DOMAIN_SIZE],
    const VerkleOpening *openings,
    size_t num_openings
);

bool verkle_multiproof_verify(
    const BarycentricPrecomp &pre,
    const Point crs_g[DOMAIN_SIZE],
    const Point &q_pt,
    const VerkleOpening *openings,
    size_t num_openings,
    const VerkleMultiproof &proof
);

} // namespace verkle
