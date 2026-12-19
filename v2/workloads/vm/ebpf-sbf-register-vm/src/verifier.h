#ifndef SBF_VERIFIER_H
#define SBF_VERIFIER_H

#include "sbf_isa.h"

typedef struct {
    SbfError err;
    uint32_t fail_pc;
    uint32_t insn_checked;
    uint32_t cfg_edges;
    uint32_t dataflow_iters;
} SbfVerifyReport;

SbfVerifyReport sbf_verify_program(const SbfInsn *prog, uint32_t n_insns);

#endif /* SBF_VERIFIER_H */
