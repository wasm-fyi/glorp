#ifndef SBF_VM_H
#define SBF_VM_H

#include "sbf_isa.h"
#include "memory.h"
#include "syscalls.h"

typedef struct {
    uint32_t return_pc;
    uint64_t saved_r6;
    uint64_t saved_r7;
    uint64_t saved_r8;
    uint64_t saved_r9;
    uint64_t saved_r10;
} SbfCallFrame;

typedef struct {
    uint64_t r[11];
    SbfCallFrame frames[SBF_MAX_CALL_DEPTH];
    uint32_t call_depth;
    uint32_t pc;
    uint64_t cu_budget;
    uint64_t cu_used;
    uint64_t insn_executed;
    SbfError trap;
    SbfMemoryMap mem;
    SbfSyscallCtx sys;
} SbfVm;

typedef struct {
    uint64_t r0;
    uint64_t cu_used;
    uint32_t err;
} SbfExecRet;

void sbf_vm_init(SbfVm *vm, uint64_t cu_budget);
SbfExecRet sbf_vm_run(SbfVm *vm, const SbfInsn *prog, uint32_t n_insns);

#endif /* SBF_VM_H */
