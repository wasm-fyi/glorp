#include "sbf_isa.h"
#include "memory.h"
#include "verifier.h"
#include "syscalls.h"
#include "vm.h"
#include "programs.h"
#include "glorp_shim.h"

static inline void put_u64_le(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)(v >> (i * 8));
}
static inline void put_u16_be(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}
static inline void put_u32_be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    uint64_t hash = glorp_fnv1a64_init();

    SbfProgBuf *pb = (SbfProgBuf *)glorp_malloc(sizeof(SbfProgBuf));
    SbfVm *vm = (SbfVm *)glorp_malloc(sizeof(SbfVm));

    /* Run 3 deterministic epochs across all 5 verified eBPF/SBF programs */
    for (uint32_t epoch = 0; epoch < 3; epoch++) {
        /* --- Suite 1: Token Ledger & BLAKE3 Binary Merkle Root --- */
        sbf_build_ledger_merkle_prog(pb);
        SbfVerifyReport vr1 = sbf_verify_program(pb->insns, pb->len);
        hash = glorp_fnv1a64_u64(hash, ((uint64_t)vr1.err << 48) | ((uint64_t)vr1.insn_checked << 16) | vr1.cfg_edges);
        if (vr1.err == SBF_OK) {
            sbf_vm_init(vm, 200000);
            uint8_t *in = vm->mem.input;
            put_u64_le(in + 0, 32);
            put_u64_le(in + 8, 64);
            for (uint32_t i = 0; i < 32; i++) {
                uint64_t bal = 10000ULL + (glorp_splitmix64(&rng) % 90000ULL);
                put_u64_le(in + 16 + i * 16, bal);
                put_u64_le(in + 16 + i * 16 + 8, epoch * 100ULL + i);
            }
            for (uint32_t t = 0; t < 64; t++) {
                uint64_t r = glorp_splitmix64(&rng);
                uint64_t from = r & 31u;
                uint64_t to   = (r >> 8) & 31u;
                uint64_t amt  = 100ULL + ((r >> 16) % 25000ULL);
                put_u64_le(in + 528 + t * 24 + 0, from);
                put_u64_le(in + 528 + t * 24 + 8, to);
                put_u64_le(in + 528 + t * 24 + 16, amt);
            }
            SbfExecRet er = sbf_vm_run(vm, pb->insns, pb->len);
            hash = glorp_fnv1a64_u64(hash, er.r0);
            hash = glorp_fnv1a64_u64(hash, er.cu_used);
            hash = glorp_fnv1a64_u64(hash, er.err);
            /* Mix full 32-byte BLAKE3 Merkle root from HEAP+512 */
            hash = glorp_fnv1a64_bytes(hash, vm->mem.heap + 512, 32);
        }

        /* --- Suite 2: XDP Packet Filter & XXH64 Flow Classifier --- */
        sbf_build_xdp_packet_filter_prog(pb);
        SbfVerifyReport vr2 = sbf_verify_program(pb->insns, pb->len);
        hash = glorp_fnv1a64_u64(hash, ((uint64_t)vr2.err << 48) | vr2.dataflow_iters);
        if (vr2.err == SBF_OK) {
            sbf_vm_init(vm, 200000);
            uint8_t *in = vm->mem.input;
            put_u64_le(in + 0, 64);
            for (uint32_t p = 0; p < 64; p++) {
                uint8_t *pkt = in + 8 + p * 64;
                uint64_t r = glorp_splitmix64(&rng);
                pkt[0] = ((p % 13) == 0) ? 0x60u : 0x45u; /* occasional IPv6 drop */
                pkt[1] = (uint8_t)(r & 0xFFu);
                put_u16_be(pkt + 2, (uint16_t)(40u + ((r >> 8) % 1400u)));
                pkt[8] = (uint8_t)(((p % 11) == 0) ? 1u : (16u + (r & 63u))); /* TTL */
                pkt[9] = (uint8_t)(((r >> 16) & 1u) ? 6u : 17u); /* TCP or UDP */
                put_u32_be(pkt + 12, 0x0A000000u | ((uint32_t)(r >> 20) & 0x0Fu));
                put_u32_be(pkt + 16, 0xAC100000u | ((uint32_t)(r >> 24) & 0x0Fu));
                put_u16_be(pkt + 20, (uint16_t)(1024u + ((r >> 32) & 0x1Fu)));
                put_u16_be(pkt + 22, (uint16_t)((r & 4u) ? 443u : 8080u));
                put_u16_be(pkt + 24, (uint16_t)(((p % 9) == 0) ? 0x0004u : 0x0018u)); /* occasional RST */
            }
            SbfExecRet er = sbf_vm_run(vm, pb->insns, pb->len);
            hash = glorp_fnv1a64_u64(hash, er.r0);
            hash = glorp_fnv1a64_u64(hash, er.cu_used);
            hash = glorp_fnv1a64_u64(hash, er.err);
            hash = glorp_fnv1a64_bytes(hash, vm->mem.heap, 64 * 8);
        }

        /* --- Suite 3: DeFi AMM Batch Router & TWAP Oracle --- */
        sbf_build_amm_router_prog(pb);
        SbfVerifyReport vr3 = sbf_verify_program(pb->insns, pb->len);
        hash = glorp_fnv1a64_u64(hash, ((uint64_t)vr3.err << 48) | vr3.insn_checked);
        if (vr3.err == SBF_OK) {
            sbf_vm_init(vm, 200000);
            uint8_t *in = vm->mem.input;
            put_u64_le(in + 0, 48);
            for (uint32_t i = 0; i < 48; i++) {
                uint8_t *pool = in + 8 + i * 48;
                uint64_t r1 = glorp_splitmix64(&rng);
                uint64_t r2 = glorp_splitmix64(&rng);
                put_u64_le(pool + 0,  1000000ULL + (r1 % 50000000ULL)); /* res_in */
                put_u64_le(pool + 8,  1000000ULL + (r2 % 50000000ULL)); /* res_out */
                put_u64_le(pool + 16, 1000ULL + ((r1 >> 16) % 500000ULL)); /* amt_in */
                put_u64_le(pool + 24, 5ULL + (i % 50u)); /* fee_bps */
                put_u64_le(pool + 32, 500000ULL + ((r2 >> 8) % 25000000ULL)); /* price_a */
                put_u64_le(pool + 40, 500000ULL + ((r2 >> 24) % 25000000ULL)); /* price_b */
            }
            SbfExecRet er = sbf_vm_run(vm, pb->insns, pb->len);
            hash = glorp_fnv1a64_u64(hash, er.r0);
            hash = glorp_fnv1a64_u64(hash, er.cu_used);
            hash = glorp_fnv1a64_u64(hash, er.err);
        }

        /* --- Suite 4: In-VM Recursive Quicksort over Signed 64-bit Integers --- */
        sbf_build_quicksort_prog(pb);
        SbfVerifyReport vr4 = sbf_verify_program(pb->insns, pb->len);
        hash = glorp_fnv1a64_u64(hash, ((uint64_t)vr4.err << 48) | vr4.cfg_edges);
        if (vr4.err == SBF_OK) {
            sbf_vm_init(vm, 250000);
            uint8_t *in = vm->mem.input;
            put_u64_le(in + 0, 64);
            for (uint32_t i = 0; i < 64; i++) {
                int64_t v = (int64_t)(glorp_splitmix64(&rng) % 2000001ULL) - 1000000LL;
                put_u64_le(in + 8 + i * 8, (uint64_t)v);
            }
            SbfExecRet er = sbf_vm_run(vm, pb->insns, pb->len);
            hash = glorp_fnv1a64_u64(hash, er.r0);
            hash = glorp_fnv1a64_u64(hash, er.cu_used);
            hash = glorp_fnv1a64_u64(hash, er.err);
            hash = glorp_fnv1a64_bytes(hash, vm->mem.heap, 64 * 8);
        }
    }

    /* --- Suite 5: Compute-Budget Trap, Stack Guard-Gap Trap & Verifier Rejection Suite --- */
    sbf_build_cu_exhaust_prog(pb);
    SbfVerifyReport vr5a = sbf_verify_program(pb->insns, pb->len);
    sbf_vm_init(vm, 500);
    SbfExecRet er5a = sbf_vm_run(vm, pb->insns, pb->len);
    hash = glorp_fnv1a64_u64(hash, ((uint64_t)vr5a.err << 32) | er5a.err);
    hash = glorp_fnv1a64_u64(hash, er5a.cu_used ^ er5a.r0);

    sbf_build_guard_violation_prog(pb);
    SbfVerifyReport vr5b = sbf_verify_program(pb->insns, pb->len);
    sbf_vm_init(vm, 500);
    SbfExecRet er5b = sbf_vm_run(vm, pb->insns, pb->len);
    hash = glorp_fnv1a64_u64(hash, ((uint64_t)vr5b.err << 32) | er5b.err);
    hash = glorp_fnv1a64_u64(hash, vm->mem.bounds_checks);

    hash = glorp_fnv1a64_u64(hash, sbf_run_verifier_negative_suite());
    return hash;
}
