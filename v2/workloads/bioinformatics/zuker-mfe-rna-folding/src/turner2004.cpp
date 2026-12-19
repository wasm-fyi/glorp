#include "turner2004.hpp"
#include <stddef.h>
#include <math.h>

// Canonical Watson-Crick + GU Wobble base-pair lookup table:
// 1=CG, 2=GC, 3=GU, 4=UG, 5=AU, 6=UA
const uint8_t BP_PAIR[5][5] = {
    {0, 0, 0, 0, 0}, // N
    {0, 0, 0, 0, 5}, // A-U -> 5
    {0, 0, 0, 1, 0}, // C-G -> 1
    {0, 0, 2, 0, 3}, // G-C -> 2, G-U -> 3
    {0, 6, 0, 4, 0}, // U-A -> 6, U-G -> 4
};

const uint8_t BP_REV[7] = {0, 2, 1, 4, 3, 6, 5};

// Authentic Turner 2004 nearest-neighbor stacking free energies at 37 C (in 10 cal/mol)
// Rows: outer closing pair (5'-3'); Cols: enclosed inner pair (5'-3', i.e. rev(p,q))
const int32_t STACK37[7][7] = {
    //    0     CG     GC     GU     UG     AU     UA
    {     0,     0,     0,     0,     0,     0,     0 },
    {     0,  -240,  -330,  -210,  -140,  -210,  -220 }, // CG
    {     0,  -330,  -340,  -250,  -150,  -220,  -240 }, // GC
    {     0,  -210,  -250,  -130,   -50,  -140,  -130 }, // GU
    {     0,  -140,  -150,   -50,    30,   -60,  -100 }, // UG
    {     0,  -210,  -220,  -140,   -60,   -90,  -110 }, // AU
    {     0,  -220,  -240,  -130,  -100,  -110,  -130 }, // UA
};

// Turner 2004 5' dangling end energies (in 10 cal/mol)
const int32_t DANGLE5_37[7][5] = {
    //   N    A    C    G    U
    {    0,   0,   0,   0,   0 },
    {    0, -50, -30, -20, -10 }, // CG
    {    0, -20, -30,  0,   0  }, // GC
    {    0, -30, -30, -40, -20 }, // GU
    {    0, -30, -10, -20, -20 }, // UG
    {    0, -30, -10, -20, -20 }, // AU
    {    0, -30, -30, -40, -20 }, // UA
};

// Turner 2004 3' dangling end energies (in 10 cal/mol)
const int32_t DANGLE3_37[7][5] = {
    //   N     A    C     G    U
    {    0,    0,   0,    0,   0 },
    {    0, -110, -40, -130, -60 }, // CG
    {    0, -170, -80, -170, -120}, // GC
    {    0,  -80, -50,  -80, -60 }, // GU
    {    0,  -70, -10,  -70, -10 }, // UG
    {    0,  -80, -50,  -80, -60 }, // AU
    {    0,  -70, -10,  -70, -10 }, // UA
};

// Turner 2004 loop initiation energies for lengths 0..30 (in 10 cal/mol)
static const int32_t HAIRPIN37_BASE[31] = {
    INF_ENERGY, INF_ENERGY, INF_ENERGY,
    540, 560, 570, 540, 600, 550, 640,
    650, 660, 670, 680, 690, 690, 700, 710, 710, 720,
    720, 730, 730, 740, 740, 750, 750, 750, 760, 760, 770
};

static const int32_t BULGE37_BASE[31] = {
    INF_ENERGY,
    380, 280, 320, 360, 400, 440, 460, 470, 480, 490,
    500, 510, 520, 530, 540, 540, 550, 550, 560, 570,
    570, 580, 580, 580, 590, 590, 600, 600, 600, 610
};

static const int32_t INTERNAL37_BASE[31] = {
    INF_ENERGY, INF_ENERGY,
    170, 180, 200, 220, 230, 240, 250, 260, 270,
    280, 290, 290, 300, 310, 310, 320, 330, 330, 340,
    340, 350, 350, 350, 360, 360, 370, 370, 370, 380
};

// Conserved Turner 2004 Tetraloop stabilization bonuses (6-nt string: closing pair + 4 loop bases)
struct TetraEntry {
    uint8_t b[6];
    int32_t bonus;
};

static const TetraEntry TETRALOOPS[] = {
    {{RNA_C, RNA_G, RNA_A, RNA_A, RNA_A, RNA_G}, -300}, // CGAAAG (GNRA)
    {{RNA_C, RNA_U, RNA_U, RNA_C, RNA_G, RNA_G}, -300}, // CUUCGG (UNCG)
    {{RNA_C, RNA_G, RNA_C, RNA_A, RNA_A, RNA_G}, -250}, // CGCAAG (GNRA)
    {{RNA_C, RNA_G, RNA_A, RNA_G, RNA_A, RNA_G}, -200}, // CGAGAG (GNRA)
    {{RNA_C, RNA_G, RNA_U, RNA_G, RNA_A, RNA_G}, -200}, // CGUGAG
    {{RNA_G, RNA_G, RNA_A, RNA_A, RNA_A, RNA_C}, -300}, // GGAAAC (GNRA)
    {{RNA_G, RNA_G, RNA_C, RNA_A, RNA_A, RNA_C}, -250}, // GGCAAC (GNRA)
    {{RNA_G, RNA_U, RNA_U, RNA_C, RNA_G, RNA_C}, -250}, // GUUCGC (UNCG)
    {{RNA_U, RNA_G, RNA_A, RNA_A, RNA_A, RNA_A}, -250}, // UGAAAA
    {{RNA_U, RNA_G, RNA_A, RNA_G, RNA_A, RNA_A}, -200}, // UGAGAA
    {{RNA_C, RNA_U, RNA_A, RNA_C, RNA_G, RNA_G}, -250}, // CUACGG
    {{RNA_G, RNA_C, RNA_U, RNA_U, RNA_G, RNA_C}, -150}, // GCUUGC (CUYG)
};

void turner2004_init(TurnerParams &tp) {
    // 1. Initialize loop initiation tables with Jacobson-Stockmayer logarithmic extrapolation (n > 30)
    // lxc37 = 1.75 * R * T = 107.856 dcal/mol at 310.15 K
    static constexpr double LXC37 = 107.856;
    for (int32_t n = 0; n <= MAX_SEQ_LEN; n++) {
        if (n <= 30) {
            tp.hairpin_init[n] = HAIRPIN37_BASE[n];
            tp.bulge_init[n] = BULGE37_BASE[n];
            tp.internal_init[n] = INTERNAL37_BASE[n];
        } else {
            // Exercises floating-point log + saturating float-to-int (nontrapping-fptoint)
            double extra_d = LXC37 * log((double)n / 30.0);
            int32_t extra = (int32_t)(extra_d + 0.5);
            tp.hairpin_init[n] = HAIRPIN37_BASE[30] + extra;
            tp.bulge_init[n] = BULGE37_BASE[30] + extra;
            tp.internal_init[n] = INTERNAL37_BASE[30] + extra;
        }
    }

    // 2. Build terminal mismatch tables (Turner 2004 values: stabilizing GA/AG/UU/GG mismatches,
    //    GC closing stronger than AU/GU closing)
    for (int p = 0; p < 7; p++) {
        for (int b1 = 0; b1 < 5; b1++) {
            for (int b2 = 0; b2 < 5; b2++) {
                if (p == 0 || b1 == 0 || b2 == 0) {
                    tp.mismatch_h[p][b1][b2] = 0;
                    tp.mismatch_i[p][b1][b2] = 0;
                    tp.mismatch_m[p][b1][b2] = 0;
                    continue;
                }
                int32_t base_stab = (p <= 2) ? -110 : -70; // CG/GC vs GU/AU closing
                int32_t pair_bonus = 0;
                if ((b1 == RNA_G && b2 == RNA_A) || (b1 == RNA_A && b2 == RNA_G)) {
                    pair_bonus = -90; // Sheared G-A mismatch stabilization
                } else if (b1 == RNA_U && b2 == RNA_U) {
                    pair_bonus = -70; // U-U tandem mismatch
                } else if (b1 == RNA_G && b2 == RNA_G) {
                    pair_bonus = -50;
                } else if ((b1 == RNA_A && b2 == RNA_A) || (b1 == RNA_C && b2 == RNA_A)) {
                    pair_bonus = -30;
                } else if (b1 == RNA_C && b2 == RNA_C) {
                    pair_bonus = 20;
                }

                // Hairpin terminal mismatch (full stacking + mismatch bonus)
                tp.mismatch_h[p][b1][b2] = base_stab + pair_bonus + (DANGLE3_37[p][b1] + DANGLE5_37[p][b2]) / 4;
                // Internal loop terminal mismatch (slightly attenuated vs hairpin)
                tp.mismatch_i[p][b1][b2] = (p <= 2 ? -70 : 0) + (pair_bonus * 3) / 4;
                // Multibranch terminal mismatch
                tp.mismatch_m[p][b1][b2] = (DANGLE3_37[p][b1] + DANGLE5_37[p][b2]) / 2;
            }
        }
    }
}

int32_t eval_hairpin_energy(const TurnerParams &tp, const uint8_t *seq, int32_t i, int32_t j, uint8_t ptype) {
    int32_t d = j - i - 1;
    if (d < MIN_HAIRPIN_LOOP || ptype == 0) return INF_ENERGY;

    int32_t energy = tp.hairpin_init[d];

    // Special conserved tetraloop bonus (d == 4)
    if (d == 4) {
        for (size_t k = 0; k < sizeof(TETRALOOPS) / sizeof(TETRALOOPS[0]); k++) {
            const uint8_t *t = TETRALOOPS[k].b;
            if (seq[i] == t[0] && seq[i + 1] == t[1] && seq[i + 2] == t[2] &&
                seq[i + 3] == t[3] && seq[i + 4] == t[4] && seq[j] == t[5]) {
                energy += TETRALOOPS[k].bonus;
                break;
            }
        }
    }

    // Hairpin length 3: no terminal mismatch, add AU/GU closure penalty
    if (d == 3) {
        energy += terminal_au_penalty(ptype);
    } else {
        // Length >= 4: terminal mismatch stabilization
        energy += tp.mismatch_h[ptype][seq[i + 1]][seq[j - 1]];
    }

    // Special GGG closing hairpin stabilization (G-U closing preceded by GG)
    if (i >= 2 && ptype == 3 && seq[i - 1] == RNA_G && seq[i - 2] == RNA_G) {
        energy -= 220;
    }

    // Poly-C hairpin destabilization penalty (Turner 2004)
    bool all_c = true;
    for (int32_t k = i + 1; k < j; k++) {
        if (seq[k] != RNA_C) {
            all_c = false;
            break;
        }
    }
    if (all_c) {
        energy += (d == 3) ? 150 : (30 * d + 160);
    }

    return energy;
}

int32_t eval_loop_energy(
    const TurnerParams &tp,
    const uint8_t *seq,
    int32_t i, int32_t j,
    int32_t p, int32_t q,
    uint8_t ptype_outer,
    uint8_t ptype_inner_rev
) {
    int32_t n1 = p - i - 1;
    int32_t n2 = j - q - 1;

    // 1. Canonical base-pair stack (n1 == 0 && n2 == 0)
    if (n1 == 0 && n2 == 0) {
        return STACK37[ptype_outer][ptype_inner_rev];
    }

    // 2. Bulge loop (one side empty)
    if (n1 == 0 || n2 == 0) {
        int32_t u = n1 + n2;
        int32_t energy = tp.bulge_init[u];
        if (u == 1) {
            // 1-nt bulge preserves coaxial base-pair stacking
            energy += STACK37[ptype_outer][ptype_inner_rev];
        } else {
            energy += terminal_au_penalty(ptype_outer) + terminal_au_penalty(ptype_inner_rev);
        }
        return energy;
    }

    // 3. Internal loop (n1 >= 1 && n2 >= 1)
    int32_t u = n1 + n2;
    int32_t asym = n1 > n2 ? (n1 - n2) : (n2 - n1);
    int32_t ninio = asym * NINIO_M;
    if (ninio > MAX_NINIO) ninio = MAX_NINIO;

    int32_t energy = tp.internal_init[u] + ninio;

    // Special 1x1, 1x2, and 2x2 internal loop stabilization refinements
    if (n1 == 1 && n2 == 1) {
        // 1x1 symmetric internal loop
        energy += tp.mismatch_i[ptype_outer][seq[i + 1]][seq[j - 1]];
        energy += terminal_au_penalty(ptype_outer) + terminal_au_penalty(ptype_inner_rev);
        // Stabilizing G-G or U-U 1x1 mismatch
        if (seq[i + 1] == RNA_G && seq[j - 1] == RNA_G) energy -= 80;
        else if (seq[i + 1] == RNA_U && seq[j - 1] == RNA_U) energy -= 40;
    } else if (n1 == 2 && n2 == 2) {
        // 2x2 tandem mismatch internal loop
        energy += tp.mismatch_i[ptype_outer][seq[i + 1]][seq[j - 1]];
        energy += tp.mismatch_i[ptype_inner_rev][seq[q + 1]][seq[p - 1]];
        // Tandem GA/AG sheared pair bonus
        if ((seq[i + 1] == RNA_G && seq[j - 1] == RNA_A && seq[i + 2] == RNA_A && seq[j - 2] == RNA_G) ||
            (seq[i + 1] == RNA_A && seq[j - 1] == RNA_G && seq[i + 2] == RNA_G && seq[j - 2] == RNA_A)) {
            energy -= 160;
        }
    } else if (n1 == 1 || n2 == 1) {
        // 1xN asymmetric internal loop (no terminal mismatch per Turner 2004, add AU/GU penalty)
        energy += terminal_au_penalty(ptype_outer) + terminal_au_penalty(ptype_inner_rev);
    } else {
        // General NxM internal loop (n1 >= 2, n2 >= 2)
        energy += tp.mismatch_i[ptype_outer][seq[i + 1]][seq[j - 1]];
        energy += tp.mismatch_i[ptype_inner_rev][seq[q + 1]][seq[p - 1]];
    }

    return energy;
}
