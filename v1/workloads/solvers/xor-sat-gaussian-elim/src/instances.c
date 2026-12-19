#include "xor_sat.h"
#include <string.h>

static void init_problem(XorCnfProblem *p, int n_vars, bool expected_sat, bool bf) {
    p->n_vars = n_vars;
    p->n_words = (n_vars + 63) / 64;
    p->n_clauses = 0;
    p->n_xors = 0;
    p->expected_sat = expected_sat;
    p->brute_force_check = bf;
    p->clauses = (CnfClause *)glorp_calloc(MAX_CNF_CLAUSES, sizeof(CnfClause));
    p->xors = (XorRow *)glorp_calloc(MAX_XOR_ROWS, sizeof(XorRow));
}

static void add_clause(XorCnfProblem *p, int len, const int16_t *lits) {
    if (p->n_clauses >= MAX_CNF_CLAUSES) return;
    CnfClause *cl = &p->clauses[p->n_clauses++];
    cl->len = (uint8_t)len;
    for (int i = 0; i < len; i++) cl->lits[i] = lits[i];
}

static void add_xor_from_vars(XorCnfProblem *p, int count, const int *vars, uint8_t rhs) {
    if (p->n_xors >= MAX_XOR_ROWS) return;
    XorRow *row = &p->xors[p->n_xors++];
    memset(row, 0, sizeof(*row));
    for (int i = 0; i < count; i++) {
        int v = vars[i];
        row->words[v >> 6] ^= (1ULL << (v & 63));
    }
    row->rhs = rhs & 1;
}

static int16_t lit_from_var(int v, uint8_t val) {
    return val ? (int16_t)(v + 1) : (int16_t)(-(v + 1));
}

/*
 * Encodes nonlinear 2-input AND constraint: z = x & y into 3 CNF clauses:
 *   (!x | !y | z), (x | !z), (y | !z)
 */
static void add_and_gate(XorCnfProblem *p, int z, int x, int y) {
    int16_t c1[3] = { lit_from_var(x, 0), lit_from_var(y, 0), lit_from_var(z, 1) };
    int16_t c2[2] = { lit_from_var(x, 1), lit_from_var(z, 0) };
    int16_t c3[2] = { lit_from_var(y, 1), lit_from_var(z, 0) };
    add_clause(p, 3, c1);
    add_clause(p, 2, c2);
    add_clause(p, 2, c3);
}

/*
 * Encodes nonlinear OR constraint: z = x | y into 3 CNF clauses:
 *   (x | y | !z), (!x | z), (!y | z)
 */
static void add_or_gate(XorCnfProblem *p, int z, int x, int y) {
    int16_t c1[3] = { lit_from_var(x, 1), lit_from_var(y, 1), lit_from_var(z, 0) };
    int16_t c2[2] = { lit_from_var(x, 0), lit_from_var(z, 1) };
    int16_t c3[2] = { lit_from_var(y, 0), lit_from_var(z, 1) };
    add_clause(p, 3, c1);
    add_clause(p, 2, c2);
    add_clause(p, 2, c3);
}

/* 1. Small n=16 coupled 3-CNF + GF(2) parity instance (verified against brute force) */
static void build_small_sanity(XorCnfProblem *p) {
    init_problem(p, 16, true, true);
    uint64_t rng = 0x123456789ABCDEF0ULL;
    uint8_t secret[16];
    for (int i = 0; i < 16; i++) {
        secret[i] = (uint8_t)(glorp_splitmix64(&rng) & 1ULL);
    }

    for (int i = 0; i < 4; i++) {
        add_and_gate(p, 8 + i, i * 2, i * 2 + 1);
        secret[8 + i] = secret[i * 2] & secret[i * 2 + 1];
    }
    for (int i = 0; i < 4; i++) {
        add_or_gate(p, 12 + i, 8 + i, i);
        secret[12 + i] = secret[8 + i] | secret[i];
    }

    for (int r = 0; r < 10; r++) {
        int vars[6];
        int cnt = 3 + (int)(glorp_splitmix64(&rng) % 4);
        for (int k = 0; k < cnt; k++) {
            vars[k] = (int)(glorp_splitmix64(&rng) % 16);
        }
        /* Avoid duplicate var cancellation canceling rhs accidentally by tracking net parity */
        add_xor_from_vars(p, cnt, vars, 0);
        XorRow *row = &p->xors[p->n_xors - 1];
        uint8_t actual_rhs = 0;
        for (int v = 0; v < 16; v++) {
            if ((row->words[0] >> v) & 1ULL) actual_rhs ^= secret[v];
        }
        row->rhs = actual_rhs;
    }
}

/* 2. n=64 Coupled Feistel / Nonlinear S-box + Linear Diffusion XOR Inversion (SAT) */
static void build_feistel_sbox_sat(XorCnfProblem *p) {
    init_problem(p, 64, true, false);
    uint64_t rng = 0xCAFEBABE11223344ULL;
    uint8_t secret[64];
    for (int i = 0; i < 24; i++) {
        secret[i] = (uint8_t)(glorp_splitmix64(&rng) & 1ULL);
    }

    /* Nonlinear layer: 16 AND/OR gates computing wires 24..39 from key/input wires 0..23 */
    for (int g = 0; g < 16; g++) {
        int x = (g * 3) % 24;
        int y = (g * 5 + 7) % 24;
        if (x == y) y = (y + 1) % 24;
        if (g & 1) {
            add_or_gate(p, 24 + g, x, y);
            secret[24 + g] = secret[x] | secret[y];
        } else {
            add_and_gate(p, 24 + g, x, y);
            secret[24 + g] = secret[x] & secret[y];
        }
    }

    /* Second nonlinear round: wires 40..63 */
    for (int g = 0; g < 24; g++) {
        int x = 24 + (g % 16);
        int y = (g * 7 + 3) % 24;
        if (g % 3 == 0) {
            add_and_gate(p, 40 + g, x, y);
            secret[40 + g] = secret[x] & secret[y];
        } else {
            add_or_gate(p, 40 + g, x, y);
            secret[40 + g] = secret[x] | secret[y];
        }
    }

    /* Dense linear diffusion XOR equations over all 64 wires (52 parity equations) */
    for (int r = 0; r < 52; r++) {
        XorRow *row = &p->xors[p->n_xors++];
        memset(row, 0, sizeof(*row));
        for (int v = 0; v < 64; v++) {
            if ((glorp_splitmix64(&rng) & 7ULL) < 3ULL) {
                row->words[0] |= (1ULL << v);
            }
        }
        uint8_t rhs = 0;
        for (int v = 0; v < 64; v++) {
            if ((row->words[0] >> v) & 1ULL) rhs ^= secret[v];
        }
        row->rhs = rhs;
    }
}

/* 3. n=96 Coupled Parity UNSAT benchmark (inconsistent linear parity hidden behind 3-CNF + XOR) */
static void build_parity_unsat(XorCnfProblem *p) {
    init_problem(p, 96, false, false);
    uint64_t rng = 0xDEADBEEF55667788ULL;
    uint8_t secret[96];
    for (int i = 0; i < 96; i++) {
        secret[i] = (uint8_t)(glorp_splitmix64(&rng) & 1ULL);
    }

    /* 72 consistent linear XOR equations, plus 1 parity sum of subset = flipped bit (UNSAT!) */
    XorRow acc;
    memset(&acc, 0, sizeof(acc));
    for (int r = 0; r < 72; r++) {
        XorRow *row = &p->xors[p->n_xors++];
        memset(row, 0, sizeof(*row));
        for (int k = 0; k < 7; k++) {
            int v = (int)(glorp_splitmix64(&rng) % 96);
            row->words[v >> 6] ^= (1ULL << (v & 63));
        }
        uint8_t rhs = 0;
        for (int v = 0; v < 96; v++) {
            if ((row->words[v >> 6] >> (v & 63)) & 1ULL) rhs ^= secret[v];
        }
        row->rhs = rhs;
        if ((r % 3) == 0) {
            for (int w = 0; w < p->n_words; w++) acc.words[w] ^= row->words[w];
            acc.rhs ^= row->rhs;
        }
    }
    /* Flip RHS on linear combination of rows -> GF(2) contradiction! */
    acc.rhs ^= 1;
    p->xors[p->n_xors++] = acc;

    /* Add 80 satisfied 3-CNF clauses so CNF propagator runs alongside GF(2) RREF */
    for (int c = 0; c < 80; c++) {
        int16_t lits[3];
        int v0 = (int)(glorp_splitmix64(&rng) % 96);
        int v1 = (v0 + 13) % 96;
        int v2 = (v0 + 41) % 96;
        lits[0] = lit_from_var(v0, secret[v0]);
        lits[1] = lit_from_var(v1, (uint8_t)(secret[v1] ^ 1));
        lits[2] = lit_from_var(v2, secret[v2]);
        add_clause(p, 3, lits);
    }
}

/* 4. n=128 LFSR + Nonlinear Filter Stream-Cipher State Recovery (SAT) */
static void build_lfsr_filter_sat(XorCnfProblem *p) {
    init_problem(p, 128, true, false);
    uint64_t rng = 0x9988776655443322ULL;
    uint8_t secret[128];
    for (int i = 0; i < 64; i++) {
        secret[i] = (uint8_t)(glorp_splitmix64(&rng) & 1ULL);
    }

    /* 64 nonlinear combiner gates on 64-bit LFSR state -> wires 64..127 */
    for (int g = 0; g < 64; g++) {
        int x = (g * 5 + 1) % 64;
        int y = (g * 11 + 17) % 64;
        if (x == y) y = (y + 1) % 64;
        if (g & 1) {
            add_and_gate(p, 64 + g, x, y);
            secret[64 + g] = secret[x] & secret[y];
        } else {
            add_or_gate(p, 64 + g, x, y);
            secret[64 + g] = secret[x] | secret[y];
        }
    }

    /* 118 keystream parity XOR equations over 128 variables */
    for (int r = 0; r < 118; r++) {
        XorRow *row = &p->xors[p->n_xors++];
        memset(row, 0, sizeof(*row));
        for (int k = 0; k < 10; k++) {
            int v = (int)(glorp_splitmix64(&rng) % 128);
            row->words[v >> 6] ^= (1ULL << (v & 63));
        }
        uint8_t rhs = 0;
        for (int v = 0; v < 128; v++) {
            if ((row->words[v >> 6] >> (v & 63)) & 1ULL) rhs ^= secret[v];
        }
        row->rhs = rhs;
    }

    /* Extra 2-CNF / 3-CNF side constraints */
    for (int c = 0; c < 48; c++) {
        int16_t lits[3];
        int v0 = (c * 7) % 64;
        int v1 = (c * 13 + 5) % 64;
        int v2 = 64 + ((c * 3) % 64);
        lits[0] = lit_from_var(v0, secret[v0]);
        lits[1] = lit_from_var(v1, (uint8_t)(secret[v1] ^ 1));
        lits[2] = lit_from_var(v2, (uint8_t)(secret[v2] ^ 1));
        add_clause(p, 3, lits);
    }
}

/* 5. n=160 Coupled LDPC-style Parity + 3-CNF benchmark (SAT) */
static void build_ldpc_coupled_sat(XorCnfProblem *p) {
    init_problem(p, 160, true, false);
    uint64_t rng = 0x517CC1B727220A95ULL;
    uint8_t secret[160];
    for (int i = 0; i < 160; i++) {
        secret[i] = (uint8_t)(glorp_splitmix64(&rng) & 1ULL);
    }

    /* 144 parity check rows of degree 7 */
    for (int r = 0; r < 144; r++) {
        XorRow *row = &p->xors[p->n_xors++];
        memset(row, 0, sizeof(*row));
        for (int k = 0; k < 7; k++) {
            int v = (int)(glorp_splitmix64(&rng) % 160);
            row->words[v >> 6] ^= (1ULL << (v & 63));
        }
        uint8_t rhs = 0;
        for (int v = 0; v < 160; v++) {
            if ((row->words[v >> 6] >> (v & 63)) & 1ULL) rhs ^= secret[v];
        }
        row->rhs = rhs;
    }

    /* 180 planted 3-CNF clauses coupling state variables */
    for (int c = 0; c < 180; c++) {
        int v0 = (int)(glorp_splitmix64(&rng) % 160);
        int v1 = (int)(glorp_splitmix64(&rng) % 160);
        int v2 = (int)(glorp_splitmix64(&rng) % 160);
        if (v1 == v0) v1 = (v1 + 1) % 160;
        if (v2 == v0 || v2 == v1) v2 = (v2 + 2) % 160;
        int16_t lits[3] = {
            lit_from_var(v0, secret[v0]),
            lit_from_var(v1, (uint8_t)(secret[v1] ^ (c & 1))),
            lit_from_var(v2, (uint8_t)(secret[v2] ^ ((c >> 1) & 1))),
        };
        add_clause(p, 3, lits);
    }
}

int build_benchmark_suite(XorCnfProblem *out_suite, int max_suite) {
    if (max_suite < 5) return 0;
    build_small_sanity(&out_suite[0]);
    build_feistel_sbox_sat(&out_suite[1]);
    build_parity_unsat(&out_suite[2]);
    build_lfsr_filter_sat(&out_suite[3]);
    build_ldpc_coupled_sat(&out_suite[4]);
    return 5;
}
