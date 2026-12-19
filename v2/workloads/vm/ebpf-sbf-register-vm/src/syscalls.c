#include "syscalls.h"
#include "glorp_shim.h"
#include "blake3.h"
#include "xxhash.h"
#include <string.h>

void sbf_syscalls_init(SbfSyscallCtx *ctx) {
    ctx->log_hash = glorp_fnv1a64_init();
    ctx->syscall_count = 0;
    ctx->blake3_calls = 0;
    ctx->xxhash_calls = 0;
    ctx->amm_calls = 0;
}

/* Saturating float-to-int AMM pricing helper (actively emits trunc_sat_f64_u / trunc_sat_f64_s) */
__attribute__((noinline))
static SbfSyscallRet syscall_amm_swap_quote(uint64_t reserve_in, uint64_t reserve_out, uint64_t amount_in, uint64_t fee_bps) {
    SbfSyscallRet ret = { 0, 120, SBF_OK };
    if (reserve_in == 0 || reserve_out == 0 || fee_bps >= 10000) {
        ret.err = SBF_ERR_SYSCALL_FAIL;
        return ret;
    }
    double rin  = (double)reserve_in;
    double rout = (double)reserve_out;
    double ain  = (double)amount_in;
    double eff_in = ain * (10000.0 - (double)fee_bps) / 10000.0;
    double raw_out = (eff_in * rout) / (rin + eff_in);
    /* Price impact in basis points (signed saturating conversion) */
    double spot = rout / rin;
    double exec_p = (eff_in > 0.0) ? (raw_out / eff_in) : spot;
    double impact_bps_f = ((spot - exec_p) / spot) * 10000.0;

    uint64_t amt_out = (uint64_t)raw_out;          /* i64.trunc_sat_f64_u */
    int32_t  impact  = (int32_t)impact_bps_f;      /* i32.trunc_sat_f64_s */
    if (impact < 0) impact = 0;
    if (impact > 9999) impact = 9999;

    /* Pack (impact_bps:16 << 48) | (amt_out & 0xFFFFFFFFFFFF) */
    ret.r0 = (((uint64_t)(uint32_t)impact) << 48) | (amt_out & 0x0000FFFFFFFFFFFFULL);
    return ret;
}

/* Saturating float-to-int TWAP oracle health-factor & collateral ratio helper */
__attribute__((noinline))
static SbfSyscallRet syscall_oracle_twap(uint64_t price_a, uint64_t price_b, uint64_t collateral, uint64_t debt) {
    SbfSyscallRet ret = { 0, 95, SBF_OK };
    double pa = (double)price_a * 1e-6;
    double pb = (double)price_b * 1e-6;
    double twap = 0.625 * pa + 0.375 * pb;
    double col_val = (double)collateral * twap;
    double ratio_bps_f = (debt > 0) ? ((col_val / (double)debt) * 10000.0) : 1000000.0;
    double delta_f = (pa - pb) * 1000000.0;

    uint32_t ratio_bps = (uint32_t)ratio_bps_f; /* i32.trunc_sat_f64_u */
    int64_t  delta_i64 = (int64_t)delta_f;      /* i64.trunc_sat_f64_s */
    if (ratio_bps > 1000000u) ratio_bps = 1000000u;

    ret.r0 = ((uint64_t)ratio_bps << 32) | ((uint64_t)delta_i64 & 0xFFFFFFFFULL);
    return ret;
}

/* Multi-value syscall dispatcher: returns {r0, cu_cost, err} */
__attribute__((noinline))
SbfSyscallRet sbf_dispatch_syscall(
    SbfSyscallCtx *ctx,
    SbfMemoryMap *mm,
    int32_t syscall_id,
    uint64_t r1, uint64_t r2, uint64_t r3, uint64_t r4, uint64_t r5
) {
    SbfSyscallRet ret = { 0, 100, SBF_OK };
    (void)r5;
    ctx->syscall_count++;

    switch (syscall_id) {
        case SYS_BLAKE3: {
            /* r1 = src vaddr, r2 = src len, r3 = dst 32-byte digest vaddr */
            uint32_t len = (uint32_t)r2;
            ret.cu_cost = 85 + (uint64_t)(len / 8u);
            SbfTranslateRet src_tr = sbf_mem_translate(mm, r1, len, false);
            if (src_tr.err != SBF_OK) { ret.err = src_tr.err; return ret; }
            SbfTranslateRet dst_tr = sbf_mem_translate(mm, r3, BLAKE3_OUT_LEN, true);
            if (dst_tr.err != SBF_OK) { ret.err = dst_tr.err; return ret; }

            blake3_hasher hasher;
            blake3_hasher_init(&hasher);
            blake3_hasher_update(&hasher, src_tr.host_ptr, len);
            blake3_hasher_finalize(&hasher, dst_tr.host_ptr, BLAKE3_OUT_LEN);

            ctx->blake3_calls++;
            /* Return first 64-bit word of digest in r0 */
            const uint8_t *d = dst_tr.host_ptr;
            ret.r0 = (uint64_t)d[0] | ((uint64_t)d[1] << 8) | ((uint64_t)d[2] << 16) | ((uint64_t)d[3] << 24)
                   | ((uint64_t)d[4] << 32) | ((uint64_t)d[5] << 40) | ((uint64_t)d[6] << 48) | ((uint64_t)d[7] << 56);
            return ret;
        }

        case SYS_XXHASH64: {
            /* r1 = src vaddr, r2 = len, r3 = seed */
            uint32_t len = (uint32_t)r2;
            ret.cu_cost = 40 + (uint64_t)(len / 16u);
            SbfTranslateRet src_tr = sbf_mem_translate(mm, r1, len, false);
            if (src_tr.err != SBF_OK) { ret.err = src_tr.err; return ret; }
            ctx->xxhash_calls++;
            ret.r0 = (uint64_t)XXH64(src_tr.host_ptr, len, r3);
            return ret;
        }

        case SYS_MEMCPY: {
            /* r1 = dst vaddr, r2 = src vaddr, r3 = len */
            uint32_t len = (uint32_t)r3;
            ret.cu_cost = 10 + (uint64_t)(len / 8u);
            SbfTranslateRet dst_tr = sbf_mem_translate(mm, r1, len, true);
            if (dst_tr.err != SBF_OK) { ret.err = dst_tr.err; return ret; }
            SbfTranslateRet src_tr = sbf_mem_translate(mm, r2, len, false);
            if (src_tr.err != SBF_OK) { ret.err = src_tr.err; return ret; }
            memmove(dst_tr.host_ptr, src_tr.host_ptr, len);
            ret.r0 = 0;
            return ret;
        }

        case SYS_MEMSET: {
            /* r1 = dst vaddr, r2 = byte val, r3 = len */
            uint32_t len = (uint32_t)r3;
            ret.cu_cost = 10 + (uint64_t)(len / 8u);
            SbfTranslateRet dst_tr = sbf_mem_translate(mm, r1, len, true);
            if (dst_tr.err != SBF_OK) { ret.err = dst_tr.err; return ret; }
            memset(dst_tr.host_ptr, (int)(r2 & 0xFFu), len);
            ret.r0 = 0;
            return ret;
        }

        case SYS_MEMCMP: {
            /* r1 = a vaddr, r2 = b vaddr, r3 = len */
            uint32_t len = (uint32_t)r3;
            ret.cu_cost = 12 + (uint64_t)(len / 8u);
            SbfTranslateRet a_tr = sbf_mem_translate(mm, r1, len, false);
            if (a_tr.err != SBF_OK) { ret.err = a_tr.err; return ret; }
            SbfTranslateRet b_tr = sbf_mem_translate(mm, r2, len, false);
            if (b_tr.err != SBF_OK) { ret.err = b_tr.err; return ret; }
            int cmp = memcmp(a_tr.host_ptr, b_tr.host_ptr, len);
            ret.r0 = (uint64_t)(int64_t)cmp;
            return ret;
        }

        case SYS_ORACLE_TWAP:
            ctx->amm_calls++;
            return syscall_oracle_twap(r1, r2, r3, r4);

        case SYS_AMM_SWAP_QUOTE:
            ctx->amm_calls++;
            return syscall_amm_swap_quote(r1, r2, r3, r4);

        case SYS_LOG_METRIC:
            ret.cu_cost = 25;
            ctx->log_hash = glorp_fnv1a64_u64(ctx->log_hash, r1);
            ctx->log_hash = glorp_fnv1a64_u64(ctx->log_hash, r2);
            ret.r0 = ctx->log_hash;
            return ret;

        default:
            ret.err = SBF_ERR_SYSCALL_FAIL;
            return ret;
    }
}
