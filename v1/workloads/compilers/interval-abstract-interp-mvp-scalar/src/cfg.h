#ifndef ABS_CFG_H
#define ABS_CFG_H

#include "domain.h"

#define MAX_BLOCKS     32
#define MAX_INSTS      192
#define MAX_VARS       48
#define MAX_BLK_INSTS  32
#define MAX_PREDS      8
#define MAX_THRESH     16

typedef enum {
    IR_NOP = 0,
    IR_CONST,
    IR_PARAM,       /* dst = param[imm0], known range [imm1, imm2] */
    IR_PHI,         /* dst = phi(op0 from imm0, op1 from imm1) */
    IR_ADD,
    IR_SUB,
    IR_MUL,
    IR_AND,
    IR_SHL,
    IR_SHR,
    IR_CMP,         /* dst = cmp(op0, op1, imm0=CmpKind) */
    IR_BITMASK_EQ,  /* dst = ((op0 & imm0) == imm1) */
    IR_BOUNDS_CHECK,/* check(0 <= op0 && op0 < op1); imm0 = check_id */
    IR_BR,          /* imm0 = target */
    IR_BRCOND,      /* op0 ? imm0 : imm1 */
    IR_RET          /* return op0 */
} IROp;

typedef struct {
    uint8_t op;
    bool    eliminated;
    int16_t dst;
    int16_t op0;
    int16_t op1;
    int32_t imm0;
    int32_t imm1;
    int32_t imm2;
} IRInst;

typedef struct {
    int16_t  n_insts;
    int16_t  insts[MAX_BLK_INSTS];
    int16_t  succ0;
    int16_t  succ1;
    int16_t  n_preds;
    int16_t  preds[MAX_PREDS];
    bool     is_loop_header;
} IRBlock;

typedef struct {
    int16_t  n_blocks;
    int16_t  n_insts;
    int16_t  n_vars;
    int16_t  n_checks;
    int16_t  n_thresh;
    int64_t  thresholds[MAX_THRESH];
    IRBlock  blocks[MAX_BLOCKS];
    IRInst   insts[MAX_INSTS];
    int16_t  rpo_order[MAX_BLOCKS];
    int16_t  rpo_len;
} IRCFG;

typedef struct {
    int64_t  checksum;
    int32_t  checks_run;
    int32_t  elim_violations;
    int32_t  retained_violations;
} EvalResult;

void cfg_init(IRCFG *c);
int  cfg_new_block(IRCFG *c);
int  cfg_new_var(IRCFG *c);
int  cfg_emit(IRCFG *c, int blk, uint8_t op, int16_t dst, int16_t op0, int16_t op1,
              int32_t imm0, int32_t imm1, int32_t imm2);
void cfg_add_threshold(IRCFG *c, int64_t t);
void cfg_finalize(IRCFG *c);
EvalResult cfg_eval(const IRCFG *c, const int32_t *params, int n_params);

void build_abs_corpus(IRCFG *c, int kind, int seed);

#endif
