#ifndef HOARE_HPP
#define HOARE_HPP

#include <stdint.h>
#include <stddef.h>

enum TermOp : int32_t {
    T_CONST = 0,
    T_VAR = 1,
    T_ADD = 2,
    T_SUB = 3,
    T_MUL = 4
};

enum CmpOp : int32_t {
    CMP_EQ = 0,
    CMP_NE = 1,
    CMP_LT = 2,
    CMP_LE = 3,
    CMP_GT = 4,
    CMP_GE = 5
};

enum FolBinOp : int32_t {
    FB_AND = 0,
    FB_OR = 1,
    FB_IMP = 2,
    FB_IFF = 3
};

enum StmtKind : uint8_t {
    S_SKIP = 0,
    S_ASSIGN,
    S_SEQ,
    S_IF,
    S_WHILE,
    S_ASSERT
};

struct Stmt {
    StmtKind kind;
    int32_t var_id;
    int32_t term_id;   /* RHS for S_ASSIGN */
    int32_t cond_fol;  /* FOL condition for S_IF / S_WHILE */
    int32_t inv_fol;   /* Loop invariant for S_WHILE / assertion for S_ASSERT */
    Stmt *a;
    Stmt *b;
};

struct HoareProc {
    int32_t pre_fol;
    int32_t post_fol;
    Stmt *body;
};

struct VCReport {
    int32_t obligations[64];
    int32_t num_obligations;
    int32_t simplified_tautologies;
    int32_t split_subgoals;
    int32_t gc_nodes;
};

/* WasmGC FOL engine in src/fol_gc.wat */
extern "C" {
void gc_fol_reset(void);
int32_t gc_term_const(int32_t val);
int32_t gc_term_var(int32_t var_id);
int32_t gc_term_bin(int32_t op, int32_t lhs, int32_t rhs);
int32_t gc_fol_bool(int32_t val);
int32_t gc_fol_cmp(int32_t cmp_op, int32_t lhs_term, int32_t rhs_term);
int32_t gc_fol_not(int32_t inner);
int32_t gc_fol_bin(int32_t bin_op, int32_t lhs, int32_t rhs);
int32_t gc_fol_quant(int32_t is_forall, int32_t var_id, int32_t body);
int32_t gc_fol_subst(int32_t fol_id, int32_t var_id, int32_t repl_term_id);
int32_t gc_fol_simplify(int32_t fol_id);
int32_t gc_fol_split_conj(int32_t fol_id, int32_t *out_ids, int32_t cap);
int32_t gc_fol_is_true(int32_t fol_id);
int32_t gc_fol_hash(int32_t fol_id);
int32_t gc_fol_node_count(void);
}

int parse_hoare_suite_json(const char *json, size_t len, HoareProc *out_procs, int max_procs);
void generate_vcs(const HoareProc *proc, VCReport *report);

#endif
