#ifndef SBF_PROGRAMS_H
#define SBF_PROGRAMS_H

#include "sbf_isa.h"

typedef struct {
    SbfInsn insns[1024];
    uint32_t len;
} SbfProgBuf;

void sbf_build_ledger_merkle_prog(SbfProgBuf *pb);
void sbf_build_xdp_packet_filter_prog(SbfProgBuf *pb);
void sbf_build_amm_router_prog(SbfProgBuf *pb);
void sbf_build_quicksort_prog(SbfProgBuf *pb);
void sbf_build_cu_exhaust_prog(SbfProgBuf *pb);
void sbf_build_guard_violation_prog(SbfProgBuf *pb);

/* Negative verifier suite returns checksum over expected rejection codes */
uint64_t sbf_run_verifier_negative_suite(void);

#endif /* SBF_PROGRAMS_H */
