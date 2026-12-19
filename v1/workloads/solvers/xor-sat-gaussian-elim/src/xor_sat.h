#ifndef XOR_SAT_H
#define XOR_SAT_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

#define MAX_VARS 192
#define MAX_WORDS ((MAX_VARS + 63) / 64)
#define MAX_CNF_CLAUSES 1024
#define MAX_CLAUSE_LITS 4
#define MAX_XOR_ROWS 256

typedef struct {
    uint8_t len;
    int16_t lits[MAX_CLAUSE_LITS]; /* 1-based signed literals: +v means x_{v-1}=1, -v means x_{v-1}=0 */
} CnfClause;

typedef struct {
    uint64_t words[MAX_WORDS];
    uint8_t rhs; /* 0 or 1 */
} XorRow;

typedef struct {
    int n_vars;
    int n_words;
    int n_clauses;
    int n_xors;
    bool expected_sat;
    bool brute_force_check;
    CnfClause *clauses;
    XorRow *xors;
} XorCnfProblem;

typedef struct {
    int n_rows;
    int n_words;
    XorRow *rows;
} Gf2Matrix;

typedef struct {
    bool sat;
    uint8_t model[MAX_VARS]; /* 0 or 1 */
    uint64_t decisions;
    uint64_t conflicts;
    uint64_t cnf_props;
    uint64_t xor_props;
    uint64_t gauss_runs;
    uint64_t row_xors;
} SolveStats;

/* GF(2) Gaussian elimination engine (gf2.c) */
void gf2_substitute_assigned(Gf2Matrix *m, const int8_t *assign, int n_vars);
int gf2_rref_and_extract(
    Gf2Matrix *m,
    const int8_t *assign,
    int8_t *out_unit_vals,
    int *out_unit_vars,
    int *out_unit_cnt,
    uint64_t *row_xors
);

/* Coupled DPLL + GF(2) solver (dpll_xor.c) */
SolveStats solve_xor_cnf(const XorCnfProblem *prob);
bool verify_xor_cnf_model(const XorCnfProblem *prob, const uint8_t *model);

/* Cryptographic & parity benchmark suite (instances.c) */
int build_benchmark_suite(XorCnfProblem *out_suite, int max_suite);

#endif /* XOR_SAT_H */
