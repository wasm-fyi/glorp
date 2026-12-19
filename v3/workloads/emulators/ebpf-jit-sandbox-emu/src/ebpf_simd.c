/*
 * Wasm 3.0 Tail-Call eBPF VM Interpreter & Relaxed-SIMD Packet Classifier.
 *
 * Determinism guarantees across V8 and Wasmtime:
 *   1. __attribute__((musttail)): Threaded eBPF class dispatch + BPF_FUNC_tail_call.
 *   2. wasm_i8x16_relaxed_swizzle: All permutation bytes strictly in [0..15].
 *   3. wasm_i32x4_relaxed_laneselect: Canonical 0 / -1 masks from wasm_i32x4_eq/gt.
 *   4. wasm_f32x4_relaxed_madd: All inputs exact integers in [-255, 255] so all
 *      products and accumulations stay < 2^20 < 2^24 (exact IEEE-754 float32).
 */
#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

typedef struct {
    uint8_t code;
    uint8_t regs;
    int16_t off;
    int32_t imm;
} BpfInsn;

typedef struct {
    uint32_t data;
    uint32_t data_end;
} XdpMd;

typedef struct {
    uint64_t regs[11];
    uint8_t stack[512];
    XdpMd xdp_md;
    void* ctx_ptr;
    uint32_t insns_executed;
    uint32_t tail_calls;
    uint32_t trapped;
} BpfVmState;

/* Implemented in src/maps.nim */
extern uint64_t glorp_bpf_helper_call(
    void* ctx_ptr, int32_t helper_id,
    uint64_t r1, uint64_t r2, uint64_t r3, uint64_t r4, uint64_t r5
);
extern int32_t glorp_bpf_tail_call_lookup(
    void* ctx_ptr, uint32_t prog_array_id, uint32_t slot_idx,
    const BpfInsn** out_insns, int32_t* out_count
);

/*
 * Relaxed-SIMD L3/L4 Packet Flow Extractor & Deterministic QoS/Anomaly Scorer.
 * Extracts canonical 16-byte flow tuple with i8x16.relaxed_swizzle, matches
 * ACL rules branchlessly with i32x4.relaxed_laneselect, and computes exact
 * integer score via f32x4.relaxed_madd.
 */
uint64_t ebpf_simd_classify_pkt(const uint8_t* pkt, uint32_t pkt_len, uint8_t* out_key16) {
    if (pkt_len < 42U) {
        for (int i = 0; i < 16; i++) out_key16[i] = 0;
        return 0ULL;
    }

    /* Permutation bytes strictly in [0..15] */
    const v128_t perm_l34 = wasm_i8x16_const(
        3, 2, 1, 0,   /* SrcIP byte-swapped */
        7, 6, 5, 4,   /* DstIP byte-swapped */
        9, 8, 11, 10, /* SrcPort, DstPort */
        12, 13, 14, 15
    );
    v128_t hdr = wasm_v128_load(pkt + 26);
    v128_t flow = wasm_i8x16_relaxed_swizzle(hdr, perm_l34);
    wasm_v128_store(out_key16, flow);

    /* Branchless 4-lane ACL match via relaxed_laneselect */
    uint8_t ip_proto = pkt[23];
    uint32_t dport = ((uint32_t)pkt[36] << 8) | (uint32_t)pkt[37];
    uint32_t sport = ((uint32_t)pkt[34] << 8) | (uint32_t)pkt[35];
    uint8_t tcp_flags = pkt[47 < pkt_len ? 47 : 40];

    v128_t obs = wasm_i32x4_make((int32_t)ip_proto, (int32_t)dport, (int32_t)sport, (int32_t)(tcp_flags & 0x3FU));
    v128_t target = wasm_i32x4_make(6, 443, 80, 2); /* TCP, HTTPS, HTTP, SYN */
    v128_t eq_mask = wasm_i32x4_eq(obs, target);   /* Canonical 0 or -1 lanes */
    v128_t hit_bonus = wasm_i32x4_make(12, 25, 18, 40);
    v128_t base_pen  = wasm_i32x4_make(4, 7, 5, 1);
    v128_t sel_w = wasm_i32x4_relaxed_laneselect(hit_bonus, base_pen, eq_mask);

    /* Exact integer feature dot-product via f32x4.relaxed_madd */
    v128_t feat_f = wasm_f32x4_make(
        (float)(int32_t)(pkt[14] & 0x0FU), /* IP IHL */
        (float)(int32_t)(pkt[22]),         /* TTL */
        (float)(int32_t)(pkt[23]),         /* Proto */
        (float)(int32_t)(pkt_len & 255U)   /* Mod length */
    );
    v128_t w_f = wasm_f32x4_convert_i32x4(sel_w);
    v128_t bias_f = wasm_f32x4_make(10.0f, 20.0f, 30.0f, 40.0f);
    v128_t score_v = wasm_f32x4_relaxed_madd(feat_f, w_f, bias_f);
    v128_t score_i = wasm_i32x4_trunc_sat_f32x4(score_v);

    int32_t total_score =
        wasm_i32x4_extract_lane(score_i, 0) +
        wasm_i32x4_extract_lane(score_i, 1) +
        wasm_i32x4_extract_lane(score_i, 2) +
        wasm_i32x4_extract_lane(score_i, 3);

    uint64_t high_risk = (dport == 23U || dport == 445U || (tcp_flags & 0x02U) != 0U) ? 1ULL : 0ULL;
    return (high_risk << 32) | (uint64_t)(uint32_t)total_score;
}

typedef uint64_t (*EbpfClsFn)(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);

static uint64_t cls_ld(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);
static uint64_t cls_ldx(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);
static uint64_t cls_st(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);
static uint64_t cls_stx(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);
static uint64_t cls_alu32(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);
static uint64_t cls_jmp(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);
static uint64_t cls_jmp32(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);
static uint64_t cls_alu64(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc);

static const EbpfClsFn kClsTable[8] = {
    cls_ld, cls_ldx, cls_st, cls_stx, cls_alu32, cls_jmp, cls_jmp32, cls_alu64
};

#define DISPATCH_NEXT(vm, insns, count, next_pc) do { \
    if ((next_pc) < 0 || (next_pc) >= (count) || (vm)->insns_executed >= 2048U) { \
        (vm)->trapped = 1U; \
        return 0ULL; \
    } \
    uint32_t cls = (uint32_t)((insns)[(next_pc)].code & 0x07U); \
    __attribute__((musttail)) return kClsTable[cls]((vm), (insns), (count), (next_pc)); \
} while (0)

static inline uint64_t mem_read(const uint8_t* addr, uint8_t sz) {
    switch (sz) {
        case 0x10: return (uint64_t)addr[0]; /* BPF_B */
        case 0x08: return (uint64_t)((uint16_t)addr[0] | ((uint16_t)addr[1] << 8)); /* BPF_H */
        case 0x00: return (uint64_t)((uint32_t)addr[0] | ((uint32_t)addr[1] << 8) |
                                     ((uint32_t)addr[2] << 16) | ((uint32_t)addr[3] << 24)); /* BPF_W */
        case 0x18: { /* BPF_DW */
            uint64_t lo = (uint64_t)((uint32_t)addr[0] | ((uint32_t)addr[1] << 8) |
                                     ((uint32_t)addr[2] << 16) | ((uint32_t)addr[3] << 24));
            uint64_t hi = (uint64_t)((uint32_t)addr[4] | ((uint32_t)addr[5] << 8) |
                                     ((uint32_t)addr[6] << 16) | ((uint32_t)addr[7] << 24));
            return lo | (hi << 32);
        }
        default: return 0ULL;
    }
}

static inline void mem_write(uint8_t* addr, uint8_t sz, uint64_t val) {
    switch (sz) {
        case 0x10:
            addr[0] = (uint8_t)val;
            break;
        case 0x08:
            addr[0] = (uint8_t)val;
            addr[1] = (uint8_t)(val >> 8);
            break;
        case 0x00:
            addr[0] = (uint8_t)val;
            addr[1] = (uint8_t)(val >> 8);
            addr[2] = (uint8_t)(val >> 16);
            addr[3] = (uint8_t)(val >> 24);
            break;
        case 0x18:
            for (int i = 0; i < 8; i++) addr[i] = (uint8_t)(val >> (i * 8));
            break;
        default:
            break;
    }
}

static uint64_t cls_ld(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc) {
    vm->insns_executed++;
    BpfInsn insn = insns[pc];
    uint8_t d = insn.regs & 0x0FU;
    if ((insn.code & 0xF8U) == 0x18U && pc + 1 < count) { /* LD_IMM64 */
        uint64_t lo = (uint64_t)(uint32_t)insn.imm;
        uint64_t hi = (uint64_t)(uint32_t)insns[pc + 1].imm;
        vm->regs[d] = lo | (hi << 32);
        DISPATCH_NEXT(vm, insns, count, pc + 2);
    }
    vm->trapped = 1U;
    return 0ULL;
}

static uint64_t cls_ldx(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc) {
    vm->insns_executed++;
    BpfInsn insn = insns[pc];
    uint8_t d = insn.regs & 0x0FU;
    uint8_t s = (insn.regs >> 4) & 0x0FU;
    uintptr_t ptr = (uintptr_t)((int64_t)vm->regs[s] + (int64_t)insn.off);
    vm->regs[d] = mem_read((const uint8_t*)ptr, insn.code & 0x18U);
    DISPATCH_NEXT(vm, insns, count, pc + 1);
}

static uint64_t cls_st(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc) {
    vm->insns_executed++;
    BpfInsn insn = insns[pc];
    uint8_t d = insn.regs & 0x0FU;
    uintptr_t ptr = (uintptr_t)((int64_t)vm->regs[d] + (int64_t)insn.off);
    mem_write((uint8_t*)ptr, insn.code & 0x18U, (uint64_t)(int64_t)insn.imm);
    DISPATCH_NEXT(vm, insns, count, pc + 1);
}

static uint64_t cls_stx(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc) {
    vm->insns_executed++;
    BpfInsn insn = insns[pc];
    uint8_t d = insn.regs & 0x0FU;
    uint8_t s = (insn.regs >> 4) & 0x0FU;
    uintptr_t ptr = (uintptr_t)((int64_t)vm->regs[d] + (int64_t)insn.off);
    mem_write((uint8_t*)ptr, insn.code & 0x18U, vm->regs[s]);
    DISPATCH_NEXT(vm, insns, count, pc + 1);
}

static uint64_t cls_alu32(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc) {
    vm->insns_executed++;
    BpfInsn insn = insns[pc];
    uint8_t d = insn.regs & 0x0FU;
    uint8_t s = (insn.regs >> 4) & 0x0FU;
    uint32_t a = (uint32_t)vm->regs[d];
    uint32_t b = (insn.code & 0x08U) ? (uint32_t)vm->regs[s] : (uint32_t)insn.imm;
    uint32_t r = a;

    switch (insn.code & 0xF0U) {
        case 0x00: r = a + b; break;
        case 0x10: r = a - b; break;
        case 0x20: r = a * b; break;
        case 0x30: r = (b != 0U) ? (a / b) : 0U; break;
        case 0x40: r = a | b; break;
        case 0x50: r = a & b; break;
        case 0x60: r = a << (b & 31U); break;
        case 0x70: r = a >> (b & 31U); break;
        case 0x80: r = (uint32_t)(-(int32_t)a); break;
        case 0x90: r = (b != 0U) ? (a % b) : 0U; break;
        case 0xA0: r = a ^ b; break;
        case 0xB0: r = b; break;
        case 0xC0: r = (uint32_t)((int32_t)a >> (b & 31U)); break;
        case 0xD0: /* BPF_END (be16/be32) */
            if (insn.imm == 16) r = ((a & 0xFFU) << 8) | ((a >> 8) & 0xFFU);
            else if (insn.imm == 32) r = __builtin_bswap32(a);
            break;
        default: break;
    }
    vm->regs[d] = (uint64_t)r;
    DISPATCH_NEXT(vm, insns, count, pc + 1);
}

static uint64_t cls_alu64(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc) {
    vm->insns_executed++;
    BpfInsn insn = insns[pc];
    uint8_t d = insn.regs & 0x0FU;
    uint8_t s = (insn.regs >> 4) & 0x0FU;
    uint64_t a = vm->regs[d];
    uint64_t b = (insn.code & 0x08U) ? vm->regs[s] : (uint64_t)(int64_t)insn.imm;
    uint64_t r = a;

    switch (insn.code & 0xF0U) {
        case 0x00: r = a + b; break;
        case 0x10: r = a - b; break;
        case 0x20: r = a * b; break;
        case 0x30: r = (b != 0ULL) ? (a / b) : 0ULL; break;
        case 0x40: r = a | b; break;
        case 0x50: r = a & b; break;
        case 0x60: r = a << (b & 63U); break;
        case 0x70: r = a >> (b & 63U); break;
        case 0x80: r = (uint64_t)(-(int64_t)a); break;
        case 0x90: r = (b != 0ULL) ? (a % b) : 0ULL; break;
        case 0xA0: r = a ^ b; break;
        case 0xB0: r = b; break;
        case 0xC0: r = (uint64_t)((int64_t)a >> (b & 63U)); break;
        default: break;
    }
    vm->regs[d] = r;
    DISPATCH_NEXT(vm, insns, count, pc + 1);
}

static inline int32_t eval_jmp_cond(uint8_t op, uint64_t a, uint64_t b) {
    switch (op) {
        case 0x10: return a == b;
        case 0x20: return a > b;
        case 0x30: return a >= b;
        case 0x40: return (a & b) != 0ULL;
        case 0x50: return a != b;
        case 0x60: return (int64_t)a > (int64_t)b;
        case 0x70: return (int64_t)a >= (int64_t)b;
        case 0xA0: return a < b;
        case 0xB0: return a <= b;
        case 0xC0: return (int64_t)a < (int64_t)b;
        case 0xD0: return (int64_t)a <= (int64_t)b;
        default: return 0;
    }
}

static uint64_t cls_jmp(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc) {
    vm->insns_executed++;
    BpfInsn insn = insns[pc];
    uint8_t op = insn.code & 0xF0U;
    uint8_t d = insn.regs & 0x0FU;
    uint8_t s = (insn.regs >> 4) & 0x0FU;

    if (op == 0x90U) { /* BPF_EXIT */
        return vm->regs[0];
    }
    if (op == 0x00U) { /* BPF_JA */
        DISPATCH_NEXT(vm, insns, count, pc + 1 + (int32_t)insn.off);
    }
    if (op == 0x80U) { /* BPF_CALL */
        if (insn.imm == 12) { /* BPF_FUNC_tail_call */
            const BpfInsn* next_insns = NULL;
            int32_t next_count = 0;
            if (vm->tail_calls < 8U &&
                glorp_bpf_tail_call_lookup(vm->ctx_ptr, (uint32_t)vm->regs[2], (uint32_t)vm->regs[3], &next_insns, &next_count)) {
                vm->tail_calls++;
                vm->regs[1] = (uint64_t)(uintptr_t)&vm->xdp_md;
                __attribute__((musttail)) return kClsTable[next_insns[0].code & 0x07U](vm, next_insns, next_count, 0);
            }
            vm->regs[0] = (uint64_t)-1LL;
            DISPATCH_NEXT(vm, insns, count, pc + 1);
        }
        vm->regs[0] = glorp_bpf_helper_call(
            vm->ctx_ptr, insn.imm,
            vm->regs[1], vm->regs[2], vm->regs[3], vm->regs[4], vm->regs[5]
        );
        DISPATCH_NEXT(vm, insns, count, pc + 1);
    }

    uint64_t a = vm->regs[d];
    uint64_t b = (insn.code & 0x08U) ? vm->regs[s] : (uint64_t)(int64_t)insn.imm;
    int32_t next_pc = eval_jmp_cond(op, a, b) ? (pc + 1 + (int32_t)insn.off) : (pc + 1);
    DISPATCH_NEXT(vm, insns, count, next_pc);
}

static uint64_t cls_jmp32(BpfVmState* vm, const BpfInsn* insns, int32_t count, int32_t pc) {
    vm->insns_executed++;
    BpfInsn insn = insns[pc];
    uint8_t op = insn.code & 0xF0U;
    uint8_t d = insn.regs & 0x0FU;
    uint8_t s = (insn.regs >> 4) & 0x0FU;
    uint32_t a = (uint32_t)vm->regs[d];
    uint32_t b = (insn.code & 0x08U) ? (uint32_t)vm->regs[s] : (uint32_t)insn.imm;
    int32_t taken = 0;

    switch (op) {
        case 0x10: taken = (a == b); break;
        case 0x20: taken = (a > b); break;
        case 0x30: taken = (a >= b); break;
        case 0x40: taken = ((a & b) != 0U); break;
        case 0x50: taken = (a != b); break;
        case 0x60: taken = ((int32_t)a > (int32_t)b); break;
        case 0x70: taken = ((int32_t)a >= (int32_t)b); break;
        case 0xA0: taken = (a < b); break;
        case 0xB0: taken = (a <= b); break;
        case 0xC0: taken = ((int32_t)a < (int32_t)b); break;
        case 0xD0: taken = ((int32_t)a <= (int32_t)b); break;
        default: break;
    }
    int32_t next_pc = taken ? (pc + 1 + (int32_t)insn.off) : (pc + 1);
    DISPATCH_NEXT(vm, insns, count, next_pc);
}

uint64_t ebpf_vm_run_tail(BpfVmState* vm, const BpfInsn* insns, int32_t count) {
    if (!vm || !insns || count <= 0) return 0ULL;
    vm->insns_executed = 0U;
    vm->tail_calls = 0U;
    vm->trapped = 0U;
    vm->regs[1] = (uint64_t)(uintptr_t)&vm->xdp_md;
    vm->regs[10] = (uint64_t)(uintptr_t)(vm->stack + 512);
    return kClsTable[insns[0].code & 0x07U](vm, insns, count, 0);
}
