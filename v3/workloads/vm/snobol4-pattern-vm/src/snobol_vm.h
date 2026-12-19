#ifndef SNOBOL_VM_H
#define SNOBOL_VM_H

#include <stdint.h>

#define SN_IMPORT __attribute__((import_module("sn_rt")))

SN_IMPORT extern void sn_reset(uint32_t cap_buf_ptr);
SN_IMPORT extern int32_t sn_lit(uint32_t off, int32_t len);
SN_IMPORT extern int32_t sn_len(int32_t n);
SN_IMPORT extern int32_t sn_pos(int32_t n);
SN_IMPORT extern int32_t sn_rpos(int32_t n);
SN_IMPORT extern int32_t sn_cset(int32_t kind, uint64_t lo, uint64_t hi);
SN_IMPORT extern int32_t sn_concat(int32_t l, int32_t r);
SN_IMPORT extern int32_t sn_alt(int32_t l, int32_t r);
SN_IMPORT extern int32_t sn_arb(void);
SN_IMPORT extern int32_t sn_bal(void);
SN_IMPORT extern int32_t sn_arbno(int32_t sub);
SN_IMPORT extern int32_t sn_fence(void);
SN_IMPORT extern int32_t sn_abort(void);
SN_IMPORT extern int32_t sn_assign(int32_t sub, int32_t var_id);
SN_IMPORT extern int32_t sn_match(int32_t pat_id, uint32_t subj_ptr, int32_t slen, int32_t anchored);
SN_IMPORT extern int32_t sn_stat_steps(void);
SN_IMPORT extern int32_t sn_stat_backtracks(void);
SN_IMPORT extern int32_t sn_stat_captures(void);

typedef struct {
    int32_t start;
    int32_t end;
} SnCapture;

#define SN_MAX_CAPTURES 32

uint64_t run_snobol_suite(void);

#endif
