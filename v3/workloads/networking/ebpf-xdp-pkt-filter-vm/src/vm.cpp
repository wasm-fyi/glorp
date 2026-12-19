#include "ebpf_isa.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include "picohttpparser.h"
#include <string.h>

namespace xdp {

static inline uint16_t bswap16(uint16_t x) { return static_cast<uint16_t>((x >> 8) | (x << 8)); }
static inline uint32_t bswap32(uint32_t x) {
    return ((x & 0x000000FFu) << 24) | ((x & 0x0000FF00u) << 8) |
           ((x & 0x00FF0000u) >> 8)  | ((x & 0xFF000000u) >> 24);
}
static inline uint64_t bswap64(uint64_t x) {
    return (static_cast<uint64_t>(bswap32(static_cast<uint32_t>(x))) << 32) |
           static_cast<uint64_t>(bswap32(static_cast<uint32_t>(x >> 32)));
}

static inline uint64_t read_ctx_field(const XdpContext &ctx, int16_t off) {
    switch (off) {
        case CTX_OFF_DATA:      return TAG_PKT | ctx.pkt_base;
        case CTX_OFF_DATA_END:  return TAG_PKT | (ctx.pkt_base + ctx.pkt_len);
        case CTX_OFF_LEN:       return ctx.pkt_len;
        case CTX_OFF_L3_OFF:    return ctx.l3_off;
        case CTX_OFF_L4_OFF:    return ctx.l4_off;
        case CTX_OFF_PROTO:     return ctx.proto;
        case CTX_OFF_TICK:      return ctx.tick;
        case CTX_OFF_META_HASH: return ctx.meta_hash;
        default:                return 0;
    }
}

static inline void write_ctx_field(XdpContext &ctx, int16_t off, uint64_t val) {
    switch (off) {
        case CTX_OFF_L3_OFF:    ctx.l3_off = static_cast<uint32_t>(val); break;
        case CTX_OFF_L4_OFF:    ctx.l4_off = static_cast<uint32_t>(val); break;
        case CTX_OFF_PROTO:     ctx.proto = static_cast<uint32_t>(val); break;
        case CTX_OFF_META_HASH: ctx.meta_hash = static_cast<uint32_t>(val); break;
        default: break;
    }
}

static inline uint64_t vm_mem_load(VmState *vm, uint64_t ptr, int16_t off, uint8_t sz) {
    const uint64_t tag = ptr & PTR_TAG_MASK;
    const int64_t addr = static_cast<int64_t>(ptr & PTR_OFF_MASK) + static_cast<int64_t>(off);

    if (tag == TAG_CTX) {
        return read_ctx_field(vm->ctx, static_cast<int16_t>(addr));
    }
    if (tag == TAG_PKT) {
        if (addr < static_cast<int64_t>(vm->ctx.pkt_base)) return 0;
        const uint32_t uaddr = static_cast<uint32_t>(addr);
        switch (sz) {
            case BPF_B:  return xdp_pkt_load8(uaddr);
            case BPF_H:  return xdp_pkt_load16(uaddr);
            case BPF_W:  return xdp_pkt_load32(uaddr);
            case BPF_DW: return xdp_pkt_load64(uaddr);
            default:     return 0;
        }
    }
    if (tag == TAG_MAP) {
        const uint32_t uaddr = static_cast<uint32_t>(addr);
        return (sz == BPF_DW) ? xdp_map_load64(uaddr) : xdp_map_load32(uaddr);
    }
    if (tag == TAG_STACK) {
        if (addr < 0 || addr + 8 > 512) return 0;
        const uint8_t *p = vm->stack + addr;
        switch (sz) {
            case BPF_B:  return p[0];
            case BPF_H:  { uint16_t v; memcpy(&v, p, 2); return v; }
            case BPF_W:  { uint32_t v; memcpy(&v, p, 4); return v; }
            case BPF_DW: { uint64_t v; memcpy(&v, p, 8); return v; }
            default:     return 0;
        }
    }
    return 0;
}

static inline void vm_mem_store(VmState *vm, uint64_t ptr, int16_t off, uint8_t sz, uint64_t val) {
    const uint64_t tag = ptr & PTR_TAG_MASK;
    const int64_t addr = static_cast<int64_t>(ptr & PTR_OFF_MASK) + static_cast<int64_t>(off);

    if (tag == TAG_CTX) {
        write_ctx_field(vm->ctx, static_cast<int16_t>(addr), val);
    } else if (tag == TAG_PKT) {
        const uint32_t uaddr = static_cast<uint32_t>(addr);
        if (sz == BPF_H) xdp_pkt_store16(uaddr, static_cast<uint32_t>(val));
        else if (sz == BPF_W) xdp_pkt_store32(uaddr, static_cast<uint32_t>(val));
    } else if (tag == TAG_MAP) {
        const uint32_t uaddr = static_cast<uint32_t>(addr);
        if (sz == BPF_DW) xdp_map_store64(uaddr, val);
        else xdp_map_store32(uaddr, static_cast<uint32_t>(val));
    } else if (tag == TAG_STACK) {
        if (addr < 0 || addr + 8 > 512) return;
        uint8_t *p = vm->stack + addr;
        switch (sz) {
            case BPF_B:  p[0] = static_cast<uint8_t>(val); break;
            case BPF_H:  { uint16_t v = static_cast<uint16_t>(val); memcpy(p, &v, 2); break; }
            case BPF_W:  { uint32_t v = static_cast<uint32_t>(val); memcpy(p, &v, 4); break; }
            case BPF_DW: { memcpy(p, &val, 8); break; }
            default: break;
        }
    }
}

static uint64_t helper_map_inc(uint32_t idx, uint64_t delta) {
    if (idx >= CNT_COUNT) return 0;
    const uint32_t off = MAP_COUNTERS_BASE + idx * 8u;
    const uint64_t nv = xdp_map_load64(off) + delta;
    xdp_map_store64(off, nv);
    return nv;
}

static uint64_t helper_lpm_lookup(VmState *vm, uint32_t ip_host) {
    LpmRule rules[64];
    const uint32_t n = (vm->lpm_rule_count > 64) ? 64 : vm->lpm_rule_count;
    xdp_map_copy_out(rules, MAP_LPM_BASE, n * sizeof(LpmRule));
    return simd_lpm_match_batch(ip_host, rules, n);
}

static uint64_t helper_csum_check(VmState *vm, uint32_t l3_off, uint32_t ihl_bytes) {
    if (l3_off + ihl_bytes > vm->ctx.pkt_len || ihl_bytes < 20 || ihl_bytes > 60) return 0;
    uint8_t hdr[64];
    xdp_pkt_copy_out(hdr, vm->ctx.pkt_base + l3_off, ihl_bytes);
    return simd_ipv4_hdr_checksum_ok(hdr, ihl_bytes);
}

// Stateful L4 flow tracker backed by isolated BPF map_mem + vendored xxHash XXH3_64bits
static uint64_t helper_flow_track(VmState *vm, uint32_t l3_off, uint32_t l4_off) {
    if (l4_off + 8 > vm->ctx.pkt_len) return 0;
    uint8_t tuple[16];
    // Src IP (4) + Dst IP (4) + Proto (1) + Ports (4) + Flags (1)
    xdp_pkt_copy_out(tuple, vm->ctx.pkt_base + l3_off + 12, 8);
    uint8_t l4_hdr[16];
    const uint32_t l4_copy = (vm->ctx.pkt_len - l4_off >= 16) ? 16 : (vm->ctx.pkt_len - l4_off);
    xdp_pkt_copy_out(l4_hdr, vm->ctx.pkt_base + l4_off, l4_copy);

    tuple[8] = static_cast<uint8_t>(vm->ctx.proto);
    tuple[9] = 0;
    tuple[10] = l4_hdr[0];
    tuple[11] = l4_hdr[1];
    tuple[12] = l4_hdr[2];
    tuple[13] = l4_hdr[3];
    tuple[14] = 0;
    tuple[15] = 0;

    const uint64_t flow_hash = XXH64(tuple, 14, 0xeb9f0001ULL);
    vm->ctx.meta_hash = static_cast<uint32_t>(flow_hash ^ (flow_hash >> 32));

    const uint16_t dst_port = static_cast<uint16_t>((static_cast<uint16_t>(l4_hdr[2]) << 8) | l4_hdr[3]);
    const uint8_t tcp_flags = (vm->ctx.proto == 6 && l4_copy >= 14) ? l4_hdr[13] : 0;
    const bool is_syn_only = (vm->ctx.proto == 6) && ((tcp_flags & 0x12u) == 0x02u);

    // Linear probing in isolated BPF MAP_FLOW_BASE inside Memory 2 ($map_mem)
    uint32_t slot = static_cast<uint32_t>(flow_hash) & FLOW_BUCKET_MASK;
    FlowEntry ent{};
    for (uint32_t probe = 0; probe < 8; ++probe) {
        const uint32_t off = MAP_FLOW_BASE + slot * sizeof(FlowEntry);
        xdp_map_copy_out(&ent, off, sizeof(FlowEntry));
        if (!ent.occupied || ent.key_hash == flow_hash) {
            if (!ent.occupied) {
                ent.key_hash = flow_hash;
                ent.pkt_count = 0;
                ent.byte_count = 0;
                ent.syn_count = 0;
                ent.flags = 0;
                ent.occupied = 1;
            }
            ent.pkt_count++;
            ent.byte_count += vm->ctx.pkt_len;
            if (is_syn_only) ent.syn_count++;
            ent.last_tick = vm->ctx.tick;
            xdp_map_copy_in(off, &ent, sizeof(FlowEntry));
            break;
        }
        slot = (slot + 1u) & FLOW_BUCKET_MASK;
    }

    // Return bitmask: bit0=SYN_FLOOD, bit1=UDP_AMP, bit2=HTTP_PORT, bit3..18=payload_off
    uint64_t verdict = 0;
    if (is_syn_only && ent.syn_count > 6) {
        verdict |= 1u;
    }
    if (vm->ctx.proto == 17 && (dst_port == 11211 || dst_port == 1900 || dst_port == 123)) {
        verdict |= 2u;
    }
    if (vm->ctx.proto == 6 && (dst_port == 80 || dst_port == 8080) && l4_copy >= 14) {
        const uint32_t tcp_hlen = static_cast<uint32_t>((l4_hdr[12] >> 4) * 4u);
        const uint32_t pay_off = l4_off + tcp_hlen;
        if (tcp_hlen >= 20 && pay_off + 12 <= vm->ctx.pkt_len) {
            verdict |= 4u;
            verdict |= (static_cast<uint64_t>(pay_off) << 8);
        }
    }
    return verdict;
}

// L7 HTTP WAF helper combining vendored picohttpparser + Wasm 3.0 relaxed-SIMD scanner
static uint64_t helper_http_inspect(VmState *vm, uint32_t pay_off) {
    if (pay_off >= vm->ctx.pkt_len) return XDP_PASS;
    uint32_t pay_len = vm->ctx.pkt_len - pay_off;
    if (pay_len > 256) pay_len = 256;

    uint8_t payload[256];
    xdp_pkt_copy_out(payload, vm->ctx.pkt_base + pay_off, pay_len);
    helper_map_inc(CNT_HTTP_INSPECTED, 1);

    // 1. Parse HTTP/1.1 request line & headers using vendored picohttpparser
    const char *method = nullptr;
    const char *path = nullptr;
    size_t method_len = 0, path_len = 0;
    int minor_version = 0;
    struct phr_header headers[12];
    size_t num_headers = 12;

    int pret = phr_parse_request(
        reinterpret_cast<const char *>(payload), pay_len,
        &method, &method_len, &path, &path_len,
        &minor_version, headers, &num_headers, 0);

    if (pret == -1) {
        // Malformed HTTP syntax -> drop
        helper_map_inc(CNT_HTTP_WAF_DROPS, 1);
        return XDP_DROP;
    }

    // 2. Relaxed-SIMD signature scan across request payload
    const uint32_t threats = simd_scan_http_threat(payload, pay_len);
    if (threats != 0) {
        helper_map_inc(CNT_HTTP_WAF_DROPS, 1);
        return XDP_DROP;
    }

    // 3. Redirect internal metrics / admin API path to isolated backend
    if (pret > 0 && path_len >= 8 && memcmp(path, "/api/met", 8) == 0) {
        helper_map_inc(CNT_HTTP_REDIRECTS, 1);
        return XDP_REDIRECT;
    }

    // Mix header count into context hash telemetry
    vm->ctx.meta_hash ^= static_cast<uint32_t>(num_headers * 0x9E3779B1u + method_len * 31u + path_len);
    return XDP_PASS;
}

// ============================================================================
// Direct-threaded Wasm 3.0 `return_call_indirect` / `return_call` eBPF VM
// ============================================================================

using HandlerFn = uint32_t (*)(VmState *vm, const BpfProgram *prog, uint32_t pc);

static uint32_t op_alu64(VmState *vm, const BpfProgram *prog, uint32_t pc);
static uint32_t op_alu32(VmState *vm, const BpfProgram *prog, uint32_t pc);
static uint32_t op_ldx(VmState *vm, const BpfProgram *prog, uint32_t pc);
static uint32_t op_stx(VmState *vm, const BpfProgram *prog, uint32_t pc);
static uint32_t op_jmp(VmState *vm, const BpfProgram *prog, uint32_t pc);
static uint32_t op_illegal(VmState *vm, const BpfProgram *prog, uint32_t pc);

static constexpr HandlerFn kClassDispatch[8] = {
    op_illegal, // 0: BPF_LD
    op_ldx,     // 1: BPF_LDX
    op_stx,     // 2: BPF_ST
    op_stx,     // 3: BPF_STX
    op_alu32,   // 4: BPF_ALU
    op_jmp,     // 5: BPF_JMP
    op_jmp,     // 6: BPF_JMP32
    op_alu64,   // 7: BPF_ALU64
};

static inline uint32_t dispatch_next(VmState *vm, const BpfProgram *prog, uint32_t pc) {
    if (__builtin_expect(pc >= prog->len || vm->insns_executed >= 2048, 0)) {
        return XDP_ABORTED;
    }
    vm->insns_executed++;
    const uint8_t cls = prog->insns[pc].code & 0x07;
    [[clang::musttail]] return kClassDispatch[cls](vm, prog, pc);
}

static uint32_t exec_prog_tail(VmState *vm, const BpfProgram *prog, uint32_t pc) {
    [[clang::musttail]] return dispatch_next(vm, prog, pc);
}

static uint32_t op_illegal(VmState *, const BpfProgram *, uint32_t) {
    return XDP_ABORTED;
}

static uint32_t op_alu64(VmState *vm, const BpfProgram *prog, uint32_t pc) {
    const BpfInsn in = prog->insns[pc];
    const uint8_t op = in.code & 0xF0;
    const uint64_t src_v = ((in.code & BPF_X) != 0)
        ? vm->regs[in.src()]
        : static_cast<uint64_t>(static_cast<int64_t>(in.imm));
    uint64_t &dst = vm->regs[in.dst()];

    switch (op) {
        case BPF_ADD:  dst += src_v; break;
        case BPF_SUB:  dst -= src_v; break;
        case BPF_MUL:  dst *= src_v; break;
        case BPF_DIV:  dst = (src_v != 0) ? (dst / src_v) : 0; break;
        case BPF_OR:   dst |= src_v; break;
        case BPF_AND:  dst &= src_v; break;
        case BPF_LSH:  dst <<= (src_v & 63u); break;
        case BPF_RSH:  dst >>= (src_v & 63u); break;
        case BPF_NEG:  dst = static_cast<uint64_t>(-static_cast<int64_t>(dst)); break;
        case BPF_MOD:  dst = (src_v != 0) ? (dst % src_v) : 0; break;
        case BPF_XOR:  dst ^= src_v; break;
        case BPF_MOV:  dst = src_v; break;
        case BPF_ARSH: dst = static_cast<uint64_t>(static_cast<int64_t>(dst) >> (src_v & 63u)); break;
        default: break;
    }
    [[clang::musttail]] return dispatch_next(vm, prog, pc + 1);
}

static uint32_t op_alu32(VmState *vm, const BpfProgram *prog, uint32_t pc) {
    const BpfInsn in = prog->insns[pc];
    const uint8_t op = in.code & 0xF0;
    const uint32_t src_v = ((in.code & BPF_X) != 0)
        ? static_cast<uint32_t>(vm->regs[in.src()])
        : static_cast<uint32_t>(in.imm);
    uint32_t d = static_cast<uint32_t>(vm->regs[in.dst()]);

    switch (op) {
        case BPF_ADD: d += src_v; break;
        case BPF_SUB: d -= src_v; break;
        case BPF_MUL: d *= src_v; break;
        case BPF_DIV: d = (src_v != 0) ? (d / src_v) : 0; break;
        case BPF_OR:  d |= src_v; break;
        case BPF_AND: d &= src_v; break;
        case BPF_LSH: d <<= (src_v & 31u); break;
        case BPF_RSH: d >>= (src_v & 31u); break;
        case BPF_XOR: d ^= src_v; break;
        case BPF_MOV: d = src_v; break;
        case BPF_END:
            if (in.imm == 16) vm->regs[in.dst()] = bswap16(static_cast<uint16_t>(d));
            else if (in.imm == 32) vm->regs[in.dst()] = bswap32(d);
            else if (in.imm == 64) vm->regs[in.dst()] = bswap64(vm->regs[in.dst()]);
            [[clang::musttail]] return dispatch_next(vm, prog, pc + 1);
        default: break;
    }
    vm->regs[in.dst()] = d;
    [[clang::musttail]] return dispatch_next(vm, prog, pc + 1);
}

static uint32_t op_ldx(VmState *vm, const BpfProgram *prog, uint32_t pc) {
    const BpfInsn in = prog->insns[pc];
    const uint8_t sz = in.code & 0x18;
    vm->regs[in.dst()] = vm_mem_load(vm, vm->regs[in.src()], in.off, sz);
    [[clang::musttail]] return dispatch_next(vm, prog, pc + 1);
}

static uint32_t op_stx(VmState *vm, const BpfProgram *prog, uint32_t pc) {
    const BpfInsn in = prog->insns[pc];
    const uint8_t sz = in.code & 0x18;
    const uint64_t val = ((in.code & 0x07) == BPF_STX)
        ? vm->regs[in.src()]
        : static_cast<uint64_t>(static_cast<int64_t>(in.imm));
    vm_mem_store(vm, vm->regs[in.dst()], in.off, sz, val);
    [[clang::musttail]] return dispatch_next(vm, prog, pc + 1);
}

static uint32_t op_jmp(VmState *vm, const BpfProgram *prog, uint32_t pc) {
    const BpfInsn in = prog->insns[pc];
    const uint8_t op = in.code & 0xF0;

    if (op == BPF_EXIT) {
        return static_cast<uint32_t>(vm->regs[0]);
    }
    if (op == BPF_JA) {
        [[clang::musttail]] return dispatch_next(vm, prog, static_cast<uint32_t>(static_cast<int32_t>(pc) + 1 + in.off));
    }
    if (op == BPF_CALL) {
        switch (static_cast<BpfHelperId>(in.imm)) {
            case BPF_FUNC_MAP_INC_COUNTER:
                vm->regs[0] = helper_map_inc(static_cast<uint32_t>(vm->regs[1]), vm->regs[2]);
                break;
            case BPF_FUNC_LPM_LOOKUP:
                vm->regs[0] = helper_lpm_lookup(vm, static_cast<uint32_t>(vm->regs[1]));
                break;
            case BPF_FUNC_FLOW_TRACK:
                vm->regs[0] = helper_flow_track(vm, static_cast<uint32_t>(vm->regs[2]), static_cast<uint32_t>(vm->regs[3]));
                break;
            case BPF_FUNC_HTTP_INSPECT:
                vm->regs[0] = helper_http_inspect(vm, static_cast<uint32_t>(vm->regs[2]));
                break;
            case BPF_FUNC_CSUM_CHECK:
                vm->regs[0] = helper_csum_check(vm, static_cast<uint32_t>(vm->regs[2]), static_cast<uint32_t>(vm->regs[3]));
                break;
            case BPF_FUNC_TAIL_CALL: {
                // Real eBPF bpf_tail_call(ctx, prog_array_idx) via Wasm 3.0 `return_call`!
                const uint32_t slot = static_cast<uint32_t>(vm->regs[2]);
                if (vm->tail_call_depth < MAX_TAIL_CALLS && slot < 16) {
                    const uint32_t target_id = xdp_map_load32(MAP_PROG_ARRAY_BASE + slot * 4u);
                    if (target_id < vm->num_progs && vm->progs[target_id].verified) {
                        vm->tail_call_depth++;
                        helper_map_inc(CNT_TAIL_CALLS, 1);
                        vm->regs[1] = TAG_CTX;
                        vm->regs[10] = TAG_STACK | 512u;
                        [[clang::musttail]] return exec_prog_tail(vm, &vm->progs[target_id], 0);
                    }
                }
                vm->regs[0] = 0;
                break;
            }
            default:
                return XDP_ABORTED;
        }
        [[clang::musttail]] return dispatch_next(vm, prog, pc + 1);
    }

    const bool is_32 = (in.code & 0x07) == BPF_JMP32;
    const uint64_t a = is_32 ? static_cast<uint32_t>(vm->regs[in.dst()]) : vm->regs[in.dst()];
    const uint64_t b = ((in.code & BPF_X) != 0)
        ? (is_32 ? static_cast<uint32_t>(vm->regs[in.src()]) : vm->regs[in.src()])
        : (is_32 ? static_cast<uint32_t>(in.imm) : static_cast<uint64_t>(static_cast<int64_t>(in.imm)));

    bool taken = false;
    switch (op) {
        case BPF_JEQ:  taken = (a == b); break;
        case BPF_JGT:  taken = (a > b); break;
        case BPF_JGE:  taken = (a >= b); break;
        case BPF_JSET: taken = ((a & b) != 0); break;
        case BPF_JNE:  taken = (a != b); break;
        case BPF_JSGT: taken = (static_cast<int64_t>(a) > static_cast<int64_t>(b)); break;
        case BPF_JSGE: taken = (static_cast<int64_t>(a) >= static_cast<int64_t>(b)); break;
        case BPF_JLT:  taken = (a < b); break;
        case BPF_JLE:  taken = (a <= b); break;
        default: break;
    }

    const uint32_t next_pc = taken
        ? static_cast<uint32_t>(static_cast<int32_t>(pc) + 1 + in.off)
        : (pc + 1);
    [[clang::musttail]] return dispatch_next(vm, prog, next_pc);
}

uint32_t run_xdp_program(VmState *vm, uint32_t prog_id) {
    if (prog_id >= vm->num_progs || !vm->progs[prog_id].verified) {
        return XDP_ABORTED;
    }
    vm->regs[0] = XDP_ABORTED;
    vm->regs[1] = TAG_CTX;
    for (int r = 2; r < 10; ++r) vm->regs[r] = 0;
    vm->regs[10] = TAG_STACK | 512u;
    vm->tail_call_depth = 0;
    vm->insns_executed = 0;
    return exec_prog_tail(vm, &vm->progs[prog_id], 0);
}

} // namespace xdp
