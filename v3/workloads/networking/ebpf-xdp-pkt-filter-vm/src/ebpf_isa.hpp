#pragma once

#include <stddef.h>
#include <stdint.h>

extern "C" {
void xdp_arenas_reset(void);
uint32_t xdp_pkt_copy_in(uint32_t dst, const void *src, uint32_t len);
uint32_t xdp_pkt_copy_out(void *dst, uint32_t src, uint32_t len);
uint32_t xdp_pkt_load8(uint32_t off);
uint32_t xdp_pkt_load16(uint32_t off);
uint32_t xdp_pkt_load32(uint32_t off);
uint64_t xdp_pkt_load64(uint32_t off);
void xdp_pkt_store16(uint32_t off, uint32_t val);
void xdp_pkt_store32(uint32_t off, uint32_t val);
uint32_t xdp_map_load32(uint32_t off);
uint64_t xdp_map_load64(uint32_t off);
void xdp_map_store32(uint32_t off, uint32_t val);
void xdp_map_store64(uint32_t off, uint64_t val);
void xdp_map_copy_in(uint32_t dst, const void *src, uint32_t len);
void xdp_map_copy_out(void *dst, uint32_t src, uint32_t len);
}

namespace xdp {

// XDP standard return verdicts
enum XdpAction : uint32_t {
    XDP_ABORTED  = 0,
    XDP_DROP     = 1,
    XDP_PASS     = 2,
    XDP_TX       = 3,
    XDP_REDIRECT = 4,
};

// Linux eBPF instruction classes (low 3 bits of opcode)
constexpr uint8_t BPF_LD    = 0x00;
constexpr uint8_t BPF_LDX   = 0x01;
constexpr uint8_t BPF_ST    = 0x02;
constexpr uint8_t BPF_STX   = 0x03;
constexpr uint8_t BPF_ALU   = 0x04;
constexpr uint8_t BPF_JMP   = 0x05;
constexpr uint8_t BPF_JMP32 = 0x06;
constexpr uint8_t BPF_ALU64 = 0x07;

// Size modifiers (bits 3..4)
constexpr uint8_t BPF_W  = 0x00; // 32-bit
constexpr uint8_t BPF_H  = 0x08; // 16-bit
constexpr uint8_t BPF_B  = 0x10; // 8-bit
constexpr uint8_t BPF_DW = 0x18; // 64-bit

// Mode modifiers (bits 5..7)
constexpr uint8_t BPF_IMM = 0x00;
constexpr uint8_t BPF_MEM = 0x60;

// Source operand modifier (bit 3)
constexpr uint8_t BPF_K = 0x00;
constexpr uint8_t BPF_X = 0x08;

// ALU opcodes (high 4 bits)
constexpr uint8_t BPF_ADD = 0x00;
constexpr uint8_t BPF_SUB = 0x10;
constexpr uint8_t BPF_MUL = 0x20;
constexpr uint8_t BPF_DIV = 0x30;
constexpr uint8_t BPF_OR  = 0x40;
constexpr uint8_t BPF_AND = 0x50;
constexpr uint8_t BPF_LSH = 0x60;
constexpr uint8_t BPF_RSH = 0x70;
constexpr uint8_t BPF_NEG = 0x80;
constexpr uint8_t BPF_MOD = 0x90;
constexpr uint8_t BPF_XOR = 0xa0;
constexpr uint8_t BPF_MOV = 0xb0;
constexpr uint8_t BPF_ARSH = 0xc0;
constexpr uint8_t BPF_END = 0xd0; // endianness swap (imm = 16, 32, 64)

// JMP opcodes (high 4 bits)
constexpr uint8_t BPF_JA   = 0x00;
constexpr uint8_t BPF_JEQ  = 0x10;
constexpr uint8_t BPF_JGT  = 0x20;
constexpr uint8_t BPF_JGE  = 0x30;
constexpr uint8_t BPF_JSET = 0x40;
constexpr uint8_t BPF_JNE  = 0x50;
constexpr uint8_t BPF_JSGT = 0x60;
constexpr uint8_t BPF_JSGE = 0x70;
constexpr uint8_t BPF_CALL = 0x80;
constexpr uint8_t BPF_EXIT = 0x90;
constexpr uint8_t BPF_JLT  = 0xa0;
constexpr uint8_t BPF_JLE  = 0xb0;

// BPF Helper IDs callable via BPF_CALL
enum BpfHelperId : int32_t {
    BPF_FUNC_MAP_INC_COUNTER = 1, // r1=counter_idx, r2=delta -> r0=new_val
    BPF_FUNC_LPM_LOOKUP      = 2, // r1=ipv4_host -> r0=blocked(1)/ok(0)
    BPF_FUNC_FLOW_TRACK      = 3, // r1=ctx_ptr, r2=l3_off, r3=l4_off -> r0=verdict_flags
    BPF_FUNC_HTTP_INSPECT    = 4, // r1=ctx_ptr, r2=payload_off -> r0=xdp_action
    BPF_FUNC_TAIL_CALL       = 5, // r1=ctx_ptr, r2=prog_array_idx -> tail-calls next stage
    BPF_FUNC_CSUM_CHECK      = 6, // r1=ctx_ptr, r2=l3_off, r3=ihl_bytes -> r0=valid(1)/bad(0)
};

// Tagged address spaces inside 64-bit eBPF registers
constexpr uint64_t PTR_TAG_MASK  = 0xF000000000000000ULL;
constexpr uint64_t PTR_OFF_MASK  = 0x00000000FFFFFFFFULL;
constexpr uint64_t TAG_CTX       = 0x1000000000000000ULL;
constexpr uint64_t TAG_PKT       = 0x2000000000000000ULL;
constexpr uint64_t TAG_MAP       = 0x3000000000000000ULL;
constexpr uint64_t TAG_STACK     = 0x4000000000000000ULL;

// XDP Context layout (accessed via TAG_CTX offsets)
constexpr int16_t CTX_OFF_DATA      = 0;  // u64 tagged pointer to pkt_mem start
constexpr int16_t CTX_OFF_DATA_END  = 8;  // u64 tagged pointer to pkt_mem end
constexpr int16_t CTX_OFF_LEN       = 16; // u32 packet length
constexpr int16_t CTX_OFF_L3_OFF    = 20; // u32 parsed L3 offset (14 or 18 for VLAN)
constexpr int16_t CTX_OFF_L4_OFF    = 24; // u32 parsed L4 offset
constexpr int16_t CTX_OFF_PROTO     = 28; // u32 IP protocol / next header
constexpr int16_t CTX_OFF_TICK      = 32; // u32 monotonic packet sequence tick
constexpr int16_t CTX_OFF_META_HASH = 36; // u32 partial flow hash

// Isolated BPF Map Arena layout inside Memory 2 ($map_mem)
constexpr uint32_t MAP_COUNTERS_BASE   = 0x00000; // 64 x u64 counters (512 B)
constexpr uint32_t MAP_PROG_ARRAY_BASE = 0x00400; // 16 x u32 program IDs (64 B)
constexpr uint32_t MAP_LPM_BASE        = 0x01000; // 256 x LpmRule (4 KB)
constexpr uint32_t MAP_FLOW_BASE       = 0x04000; // 4096 x FlowEntry (128 KB)
constexpr uint32_t FLOW_BUCKETS        = 4096;
constexpr uint32_t FLOW_BUCKET_MASK    = FLOW_BUCKETS - 1;
constexpr uint32_t MAX_LPM_RULES       = 256;
constexpr uint32_t MAX_PROGS           = 8;
constexpr uint32_t MAX_TAIL_CALLS      = 16;
constexpr uint32_t MAX_INSNS_PER_PROG  = 256;

// Counter indices in MAP_COUNTERS_BASE
enum CounterIdx : uint32_t {
    CNT_XDP_ABORTED = 0,
    CNT_XDP_DROP = 1,
    CNT_XDP_PASS = 2,
    CNT_XDP_TX = 3,
    CNT_XDP_REDIRECT = 4,
    CNT_ETH_VLAN = 5,
    CNT_IPV4_PKTS = 6,
    CNT_IPV6_PKTS = 7,
    CNT_TCP_PKTS = 8,
    CNT_UDP_PKTS = 9,
    CNT_ICMP_PKTS = 10,
    CNT_LPM_DROPS = 11,
    CNT_SYN_FLOOD_DROPS = 12,
    CNT_UDP_AMP_DROPS = 13,
    CNT_HTTP_INSPECTED = 14,
    CNT_HTTP_WAF_DROPS = 15,
    CNT_HTTP_REDIRECTS = 16,
    CNT_TAIL_CALLS = 17,
    CNT_TOTAL_BYTES = 18,
    CNT_COUNT = 20,
};

struct BpfInsn {
    uint8_t code;
    uint8_t regs; // dst = regs & 0x0F, src = regs >> 4
    int16_t off;
    int32_t imm;

    inline uint8_t dst() const { return regs & 0x0F; }
    inline uint8_t src() const { return regs >> 4; }
};

struct BpfProgram {
    uint32_t id;
    uint32_t len;
    BpfInsn insns[MAX_INSNS_PER_PROG];
    bool verified;
};

struct LpmRule {
    uint32_t network; // host-order masked prefix
    uint32_t mask;    // host-order CIDR mask
    uint32_t prefix_len;
    uint32_t action;  // 1 = drop
};

struct FlowEntry {
    uint64_t key_hash;
    uint32_t pkt_count;
    uint32_t byte_count;
    uint32_t syn_count;
    uint32_t last_tick;
    uint32_t flags;
    uint32_t occupied;
};

struct XdpContext {
    uint32_t pkt_base;
    uint32_t pkt_len;
    uint32_t l3_off;
    uint32_t l4_off;
    uint32_t proto;
    uint32_t tick;
    uint32_t meta_hash;
};

struct VmState {
    uint64_t regs[11];
    uint8_t stack[512];
    XdpContext ctx;
    const BpfProgram *progs;
    uint32_t num_progs;
    uint32_t tail_call_depth;
    uint32_t insns_executed;
    uint32_t lpm_rule_count;
};

// Convenience eBPF assembler helpers
constexpr BpfInsn insn(uint8_t code, uint8_t dst, uint8_t src, int16_t off, int32_t imm) {
    return BpfInsn{code, static_cast<uint8_t>((dst & 0x0F) | ((src & 0x0F) << 4)), off, imm};
}
constexpr BpfInsn mov64_imm(uint8_t d, int32_t imm) { return insn(BPF_ALU64 | BPF_MOV | BPF_K, d, 0, 0, imm); }
constexpr BpfInsn mov64_reg(uint8_t d, uint8_t s)   { return insn(BPF_ALU64 | BPF_MOV | BPF_X, d, s, 0, 0); }
constexpr BpfInsn alu64_imm(uint8_t op, uint8_t d, int32_t imm) { return insn(BPF_ALU64 | op | BPF_K, d, 0, 0, imm); }
constexpr BpfInsn alu64_reg(uint8_t op, uint8_t d, uint8_t s)   { return insn(BPF_ALU64 | op | BPF_X, d, s, 0, 0); }
constexpr BpfInsn alu32_imm(uint8_t op, uint8_t d, int32_t imm) { return insn(BPF_ALU | op | BPF_K, d, 0, 0, imm); }
constexpr BpfInsn be_swap(uint8_t d, int32_t bits)  { return insn(BPF_ALU | BPF_END | BPF_X, d, 0, 0, bits); }
constexpr BpfInsn ldx_mem(uint8_t sz, uint8_t d, uint8_t s, int16_t off) { return insn(BPF_LDX | sz | BPF_MEM, d, s, off, 0); }
constexpr BpfInsn stx_mem(uint8_t sz, uint8_t d, uint8_t s, int16_t off) { return insn(BPF_STX | sz | BPF_MEM, d, s, off, 0); }
constexpr BpfInsn jmp_imm(uint8_t op, uint8_t d, int32_t imm, int16_t off) { return insn(BPF_JMP | op | BPF_K, d, 0, off, imm); }
constexpr BpfInsn jmp_reg(uint8_t op, uint8_t d, uint8_t s, int16_t off)   { return insn(BPF_JMP | op | BPF_X, d, s, off, 0); }
constexpr BpfInsn jmp_a(int16_t off) { return insn(BPF_JMP | BPF_JA, 0, 0, off, 0); }
constexpr BpfInsn call_helper(BpfHelperId id) { return insn(BPF_JMP | BPF_CALL, 0, 0, 0, static_cast<int32_t>(id)); }
constexpr BpfInsn bpf_exit() { return insn(BPF_JMP | BPF_EXIT, 0, 0, 0, 0); }

// Component entry points
bool verify_program(BpfProgram &prog, uint32_t &out_audit_hash);
uint32_t run_xdp_program(VmState *vm, uint32_t prog_id);
void build_xdp_programs(BpfProgram *progs, uint32_t &out_count);
void init_bpf_maps(VmState *vm);
uint32_t simd_scan_http_threat(const uint8_t *buf, uint32_t len);
uint32_t simd_lpm_match_batch(uint32_t ip_host, const LpmRule *rules, uint32_t count);
uint32_t simd_ipv4_hdr_checksum_ok(const uint8_t *hdr, uint32_t ihl_bytes);
uint64_t run_packet_workload(VmState *vm);

} // namespace xdp
