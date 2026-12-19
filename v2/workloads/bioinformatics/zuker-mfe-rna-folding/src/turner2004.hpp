#ifndef TURNER2004_HPP
#define TURNER2004_HPP

#include <stdint.h>

// RNA nucleotide codes (matching ViennaRNA convention)
static constexpr uint8_t RNA_N = 0;
static constexpr uint8_t RNA_A = 1;
static constexpr uint8_t RNA_C = 2;
static constexpr uint8_t RNA_G = 3;
static constexpr uint8_t RNA_U = 4;

// Canonical base-pair type codes (0 = cannot pair)
// 1: CG, 2: GC, 3: GU, 4: UG, 5: AU, 6: UA
static constexpr int32_t INF_ENERGY = 10000000; // +100,000 kcal/mol (safe against 32-bit overflow)
static constexpr int32_t MIN_HAIRPIN_LOOP = 3;
static constexpr int32_t MAX_INTERNAL_LOOP = 30;
static constexpr int32_t MAX_SEQ_LEN = 256;

// Turner 2004 thermodynamic constants in dcal/mol (10 cal/mol = 0.01 kcal/mol)
static constexpr int32_t TERMINAL_AU_PENALTY = 50;
static constexpr int32_t ML_CLOSING = 930; // Multibranch closing penalty (+9.30 kcal/mol)
static constexpr int32_t ML_INTERN  = -90; // Per-helix multibranch offset (-0.90 kcal/mol)
static constexpr int32_t ML_BASE    = 0;   // Unpaired base inside multibranch loop
static constexpr int32_t NINIO_M    = 60;  // Internal loop asymmetry coefficient
static constexpr int32_t MAX_NINIO  = 300; // Maximum asymmetry penalty

struct TurnerParams {
    int32_t hairpin_init[MAX_SEQ_LEN + 1];
    int32_t bulge_init[MAX_SEQ_LEN + 1];
    int32_t internal_init[MAX_SEQ_LEN + 1];
    int32_t mismatch_h[7][5][5];
    int32_t mismatch_i[7][5][5];
    int32_t mismatch_m[7][5][5];
};

extern const uint8_t BP_PAIR[5][5];
extern const uint8_t BP_REV[7];
extern const int32_t STACK37[7][7];
extern const int32_t DANGLE5_37[7][5];
extern const int32_t DANGLE3_37[7][5];

// Initializes extrapolated loop tables (Jacobson-Stockmayer log law) and terminal mismatch tables
void turner2004_init(TurnerParams &tp);

// Evaluates Hairpin loop free energy closed by canonical pair (i, j)
int32_t eval_hairpin_energy(const TurnerParams &tp, const uint8_t *seq, int32_t i, int32_t j, uint8_t ptype);

// Evaluates Stacking, Bulge, or Internal loop free energy between outer pair (i, j) and inner pair (p, q)
int32_t eval_loop_energy(
    const TurnerParams &tp,
    const uint8_t *seq,
    int32_t i, int32_t j,
    int32_t p, int32_t q,
    uint8_t ptype_outer,
    uint8_t ptype_inner_rev
);

// Penalty for closing or branching an AU/GU terminal pair (types 3, 4, 5, 6)
static inline int32_t terminal_au_penalty(uint8_t ptype) {
    return (ptype >= 3) ? TERMINAL_AU_PENALTY : 0;
}

#endif // TURNER2004_HPP
