#pragma once
#include <stdint.h>

extern "C" {
void parrot_gc_reset(void);
void parrot_new_int(int32_t r, int32_t v);
void parrot_new_float(int32_t r, double f);
void parrot_new_str(int32_t r, int32_t hash, int32_t slen);
void parrot_new_array(int32_t r);
void parrot_new_hash(int32_t r);
void parrot_pmc_add(int32_t dst, int32_t r1, int32_t r2);
void parrot_pmc_mul(int32_t dst, int32_t r1, int32_t r2);
void parrot_pmc_get_keyed(int32_t dst, int32_t agg, int32_t k);
int32_t parrot_pmc_set_keyed(int32_t agg, int32_t k, int32_t src);
int32_t parrot_pmc_get_int(int32_t r);
int32_t parrot_pmc_elements(int32_t r);
void parrot_push_frame(int32_t copy_count);
void parrot_pop_frame(int32_t ret_reg);
int32_t parrot_get_stat(int32_t which);
}

enum PirOp : uint8_t {
    PIR_SET_I_IC = 0,
    PIR_NEW_INT,
    PIR_NEW_FLOAT,
    PIR_NEW_STR,
    PIR_NEW_ARRAY,
    PIR_NEW_HASH,
    PIR_ADD_P,
    PIR_MUL_P,
    PIR_GET_KEYED,
    PIR_SET_KEYED,
    PIR_ELEMENTS,
    PIR_GET_INT,
    PIR_ADD_I,
    PIR_LT_I_BRANCH,
    PIR_BRANCH,
    PIR_CALL_SUB,
    PIR_RET,
    PIR_HALT
};

struct PirInsn {
    PirOp op;
    int32_t a;
    int32_t b;
    int32_t c;
    double dval;
};

struct PirProgram {
    PirInsn insns[128];
    int32_t len;
};

void build_pir_program(int32_t prog_id, uint32_t seed, PirProgram &out);
uint64_t run_pir_program(const PirProgram &prog);
