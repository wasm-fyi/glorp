#ifndef INLINER_IR_H
#define INLINER_IR_H

#include <stdint.h>
#include <stdbool.h>

#define MAX_FUNCS       32
#define MAX_BLOCKS      64
#define MAX_INSTS       256
#define MAX_VALS        256
#define MAX_BLK_INSTS   64
#define MAX_ARGS        4

typedef enum {
    OP_NOP = 0,
    OP_CONST,
    OP_ARG,
    OP_ADD,
    OP_SUB,
    OP_MUL,
    OP_AND,
    OP_OR,
    OP_XOR,
    OP_SHL,
    OP_SHR,
    OP_SLT,
    OP_SEQ,
    OP_SELECT,
    OP_PHI,
    OP_CALL,    /* dst = call fn_id(op0, op1, op2, op3); imm0 = fn_id, imm1 = argc, imm2 = call_freq */
    OP_BR,      /* imm0 = target */
    OP_BRCOND,  /* op0 ? imm0 : imm1 */
    OP_RET      /* return op0 */
} Opcode;

typedef struct {
    uint8_t op;
    int8_t  imm8;     /* signed compact immediate delta (exercises sign-extension) */
    int16_t dst;
    int16_t op0;
    int16_t op1;
    int16_t op2;
    int16_t op3;
    int32_t imm0;
    int32_t imm1;
    int32_t imm2;
} Inst;

typedef struct {
    bool    alive;
    uint16_t n_insts;
    int16_t insts[MAX_BLK_INSTS];
    int16_t succ0;
    int16_t succ1;
} Block;

typedef struct {
    bool     alive;
    bool     exported;
    bool     has_recursion;
    uint8_t  n_args;
    uint16_t n_blocks;
    uint16_t n_insts;
    uint16_t n_vals;
    uint16_t inline_depth;
    Block    blocks[MAX_BLOCKS];
    Inst     insts[MAX_INSTS];
} Function;

typedef struct {
    uint16_t n_funcs;
    Function funcs[MAX_FUNCS];
} Module;

void mod_init(Module *m);
int  mod_new_func(Module *m, uint8_t n_args, bool exported);
int  fn_new_block(Function *f);
int  fn_new_val(Function *f);
int  fn_emit(Function *f, int blk, uint8_t op, int16_t dst,
             int16_t op0, int16_t op1, int16_t op2, int16_t op3,
             int32_t imm0, int32_t imm1, int32_t imm2, int8_t imm8);

int  fn_live_inst_count(const Function *f);
void fn_recompute_succs(Function *f);
void fn_simplify_constants(Function *f);
int32_t mod_eval(const Module *m, int fn_id, const int32_t *args, int argc, int depth);

void build_corpus_program(Module *m, int kind, int seed);

#endif
