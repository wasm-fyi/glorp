#ifndef SBF_SYSCALLS_H
#define SBF_SYSCALLS_H

#include "memory.h"

/* Multi-value return struct for syscall dispatcher:
 * Compiled with -mmultivalue -Xclang -target-abi -Xclang experimental-mv
 * so Wasm function emits (result i64 i64 i32). */
typedef struct {
    uint64_t r0;
    uint64_t cu_cost;
    uint32_t err;
} SbfSyscallRet;

typedef struct {
    uint64_t log_hash;
    uint64_t syscall_count;
    uint64_t blake3_calls;
    uint64_t xxhash_calls;
    uint64_t amm_calls;
} SbfSyscallCtx;

void sbf_syscalls_init(SbfSyscallCtx *ctx);

SbfSyscallRet sbf_dispatch_syscall(
    SbfSyscallCtx *ctx,
    SbfMemoryMap *mm,
    int32_t syscall_id,
    uint64_t r1, uint64_t r2, uint64_t r3, uint64_t r4, uint64_t r5
);

#endif /* SBF_SYSCALLS_H */
