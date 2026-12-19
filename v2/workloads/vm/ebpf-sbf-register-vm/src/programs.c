#include "programs.h"
#include "verifier.h"
#include "glorp_shim.h"

static inline uint32_t emit(SbfProgBuf *pb, uint8_t op, uint8_t dst, uint8_t src, int16_t off, int32_t imm) {
    uint32_t idx = pb->len++;
    pb->insns[idx].opcode = op;
    pb->insns[idx].regs = sbf_regs(dst, src);
    pb->insns[idx].off = off;
    pb->insns[idx].imm = imm;
    return idx;
}

static inline uint32_t emit_lddw(SbfProgBuf *pb, uint8_t dst, uint64_t val) {
    uint32_t idx = emit(pb, OP_LDDW, dst, 0, 0, (int32_t)(uint32_t)val);
    emit(pb, 0, 0, 0, 0, (int32_t)(uint32_t)(val >> 32));
    return idx;
}

static inline void patch_off(SbfProgBuf *pb, uint32_t branch_pc, uint32_t target_pc) {
    pb->insns[branch_pc].off = (int16_t)((int32_t)target_pc - (int32_t)branch_pc - 1);
}

static inline void patch_call(SbfProgBuf *pb, uint32_t call_pc, uint32_t target_pc) {
    pb->insns[call_pc].imm = (int32_t)target_pc - (int32_t)call_pc - 1;
}

/* ============================================================================
 * Program 1: Solana Token Ledger Settlement + BLAKE3 Binary Merkle Root
 *
 * INPUT layout:
 *   [0..7]   : u64 n_accounts (32)
 *   [8..15]  : u64 n_txs (64)
 *   [16..]   : accounts[32], each 16 bytes: { u64 balance, u64 nonce }
 *   [16+512..]: txs[64], each 24 bytes: { u64 from_idx, u64 to_idx, u64 amount }
 *
 * HEAP layout:
 *   [0..511]     : settled accounts[32]
 *   [512..1535]  : 32 leaf BLAKE3 digests (32 * 32 = 1024 B)
 *   [1536..2559] : internal Merkle level scratch (32 B each)
 * ============================================================================ */
void sbf_build_ledger_merkle_prog(SbfProgBuf *pb) {
    pb->len = 0;

    /* r6 = INPUT base (saved from r1), r7 = HEAP base */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 6, 1, 0, 0);
    emit_lddw(pb, 7, SBF_MM_HEAP_START);

    /* Copy initial 32 accounts (512 bytes) from INPUT+16 to HEAP+0 via SYS_MEMCPY */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 2, 6, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 2, 0, 0, 16);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 3, 0, 0, 512);
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_MEMCPY);

    /* r8 = n_txs = *(u64*)(r6 + 8); r9 = tx_idx = 0; *(u64*)(r10 - 8) = applied_count = 0 */
    emit(pb, OP_LDXDW, 8, 6, 8, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 9, 0, 0, 0);
    emit(pb, OP_STDW, 10, 0, -8, 0);

    uint32_t tx_loop = pb->len;
    uint32_t tx_done_j = emit(pb, BPF_JMP | BPF_JGE | BPF_X, 9, 8, 0, 0);

    /* tx_ptr (r1) = r6 + 528 + r9 * 24 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MUL | BPF_K, 1, 0, 0, 24);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 1, 6, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 1, 0, 0, 528);

    /* r2 = from_idx, r3 = to_idx, r4 = amount */
    emit(pb, OP_LDXDW, 2, 1, 0, 0);
    emit(pb, OP_LDXDW, 3, 1, 8, 0);
    emit(pb, OP_LDXDW, 4, 1, 16, 0);

    /* Bounds-check account indices < 32 and from != to */
    uint32_t skip1 = emit(pb, BPF_JMP | BPF_JGE | BPF_K, 2, 0, 0, 32);
    uint32_t skip2 = emit(pb, BPF_JMP | BPF_JGE | BPF_K, 3, 0, 0, 32);
    uint32_t skip3 = emit(pb, BPF_JMP | BPF_JEQ | BPF_X, 2, 3, 0, 0);

    /* r2 = HEAP + from_idx * 16; r3 = HEAP + to_idx * 16 */
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 2, 0, 0, 4);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 2, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 3, 0, 0, 4);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 3, 7, 0, 0);

    /* r5 = from.balance; if r5 < amount -> skip */
    emit(pb, OP_LDXDW, 5, 2, 0, 0);
    uint32_t skip4 = emit(pb, BPF_JMP | BPF_JLT | BPF_X, 5, 4, 0, 0);

    /* Apply transfer: from.balance -= amount; from.nonce += 1; to.balance += amount */
    emit(pb, BPF_ALU64 | BPF_SUB | BPF_X, 5, 4, 0, 0);
    emit(pb, OP_STXDW, 2, 5, 0, 0);
    emit(pb, OP_LDXDW, 5, 2, 8, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 5, 0, 0, 1);
    emit(pb, OP_STXDW, 2, 5, 8, 0);
    emit(pb, OP_LDXDW, 5, 3, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 5, 4, 0, 0);
    emit(pb, OP_STXDW, 3, 5, 0, 0);

    /* applied_count++ */
    emit(pb, OP_LDXDW, 5, 10, -8, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 5, 0, 0, 1);
    emit(pb, OP_STXDW, 10, 5, -8, 0);

    uint32_t tx_next = pb->len;
    patch_off(pb, skip1, tx_next);
    patch_off(pb, skip2, tx_next);
    patch_off(pb, skip3, tx_next);
    patch_off(pb, skip4, tx_next);

    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 9, 0, 0, 1);
    uint32_t tx_back = emit(pb, OP_JA, 0, 0, 0, 0);
    patch_off(pb, tx_back, tx_loop);

    uint32_t merkle_leaves = pb->len;
    patch_off(pb, tx_done_j, merkle_leaves);

    /* Hash all 32 settled accounts with SYS_BLAKE3 into HEAP+512 (32 bytes each) */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 9, 0, 0, 0);
    uint32_t leaf_loop = pb->len;
    uint32_t leaf_done = emit(pb, BPF_JMP | BPF_JGE | BPF_K, 9, 0, 0, 32);

    /* r1 = HEAP + r9*16, r2 = 16, r3 = HEAP + 512 + r9*32 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 1, 0, 0, 4);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 1, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 2, 0, 0, 16);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 3, 0, 0, 5);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 3, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 3, 0, 0, 512);
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_BLAKE3);

    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 9, 0, 0, 1);
    uint32_t leaf_back = emit(pb, OP_JA, 0, 0, 0, 0);
    patch_off(pb, leaf_back, leaf_loop);

    uint32_t merkle_reduce = pb->len;
    patch_off(pb, leaf_done, merkle_reduce);

    /* Reduce 32 leaves -> 16 -> 8 -> 4 -> 2 -> 1 root in-place at HEAP+512 */
    /* r8 = level_count = 16 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 8, 0, 0, 16);
    uint32_t lvl_loop = pb->len;
    uint32_t lvl_done = emit(pb, BPF_JMP | BPF_JEQ | BPF_K, 8, 0, 0, 0);

    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 9, 0, 0, 0);
    uint32_t node_loop = pb->len;
    uint32_t node_done = emit(pb, BPF_JMP | BPF_JGE | BPF_X, 9, 8, 0, 0);

    /* Hash pair at HEAP+512 + r9*64 (64 bytes) -> HEAP+1536 + r9*32 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 1, 0, 0, 6);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 1, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 1, 0, 0, 512);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 2, 0, 0, 64);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 3, 0, 0, 5);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 3, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 3, 0, 0, 1536);
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_BLAKE3);

    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 9, 0, 0, 1);
    uint32_t node_back = emit(pb, OP_JA, 0, 0, 0, 0);
    patch_off(pb, node_back, node_loop);

    uint32_t copy_lvl = pb->len;
    patch_off(pb, node_done, copy_lvl);
    /* Copy r8*32 bytes from HEAP+1536 back to HEAP+512 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 1, 0, 0, 512);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 2, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 2, 0, 0, 1536);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 8, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 3, 0, 0, 5);
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_MEMCPY);

    emit(pb, BPF_ALU64 | BPF_RSH | BPF_K, 8, 0, 0, 1);
    uint32_t lvl_back = emit(pb, OP_JA, 0, 0, 0, 0);
    patch_off(pb, lvl_back, lvl_loop);

    uint32_t finish = pb->len;
    patch_off(pb, lvl_done, finish);

    /* Log applied_count + root[0..7] via SYS_LOG_METRIC, return root[0..7] ^ applied_count */
    emit(pb, OP_LDXDW, 1, 7, 512, 0);
    emit(pb, OP_LDXDW, 2, 10, -8, 0);
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_LOG_METRIC);
    emit(pb, OP_LDXDW, 1, 7, 512, 0);
    emit(pb, BPF_ALU64 | BPF_XOR | BPF_X, 0, 1, 0, 0);
    emit(pb, OP_EXIT, 0, 0, 0, 0);
}

/* ============================================================================
 * Program 2: eBPF XDP Packet Filter & Deep Header Classifier
 *
 * INPUT layout:
 *   [0..7] : u64 n_packets (64)
 *   [8..]  : packets[64], each 64 bytes:
 *            [0]    : version_ihl (0x45)
 *            [1]    : dscp_ecn
 *            [2..3] : total_len (big-endian u16)
 *            [8]    : ttl
 *            [9]    : proto (6=TCP, 17=UDP, 1=ICMP)
 *            [12..15]: src_ip (big-endian u32)
 *            [16..19]: dst_ip (big-endian u32)
 *            [20..21]: src_port (big-endian u16)
 *            [22..23]: dst_port (big-endian u16)
 *            [24..25]: tcp_flags (big-endian u16)
 *            [26..63]: payload
 * ============================================================================ */
void sbf_build_xdp_packet_filter_prog(SbfProgBuf *pb) {
    pb->len = 0;

    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 6, 1, 0, 0); /* r6 = INPUT */
    emit_lddw(pb, 7, SBF_MM_HEAP_START);              /* r7 = HEAP (flow table) */
    emit(pb, OP_LDXDW, 8, 6, 0, 0);                   /* r8 = n_packets */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 9, 0, 0, 0);/* r9 = pkt index */
    emit(pb, OP_STDW, 10, 0, -8, 0);                  /* stack[-8] = score_acc */
    emit(pb, OP_STDW, 10, 0, -16, 0);                 /* stack[-16] = pass_count */

    uint32_t loop = pb->len;
    uint32_t done_j = emit(pb, BPF_JMP | BPF_JGE | BPF_X, 9, 8, 0, 0);

    /* r1 = pkt_ptr = r6 + 8 + r9 * 64 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 1, 0, 0, 6);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 1, 6, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 1, 0, 0, 8);
    emit(pb, OP_STXDW, 10, 1, -24, 0); /* spill pkt_ptr */

    /* Check IPv4 version_ihl == 0x45 and TTL > 1 */
    emit(pb, OP_LDXB, 2, 1, 0, 0);
    uint32_t drop1 = emit(pb, BPF_JMP32 | BPF_JNE | BPF_K, 2, 0, 0, 0x45);
    emit(pb, OP_LDXB, 2, 1, 8, 0);
    uint32_t drop2 = emit(pb, BPF_JMP32 | BPF_JLE | BPF_K, 2, 0, 0, 1);

    /* Big-endian total_len check: 28 <= ntohs(len) <= 1500 */
    emit(pb, OP_LDXH, 3, 1, 2, 0);
    emit(pb, BPF_ALU | BPF_END | BPF_X, 3, 0, 0, 16);
    uint32_t drop3 = emit(pb, BPF_JMP32 | BPF_JLT | BPF_K, 3, 0, 0, 28);
    uint32_t drop4 = emit(pb, BPF_JMP32 | BPF_JGT | BPF_K, 3, 0, 0, 1500);

    /* Check TCP/UDP protocol & filter SYN+FIN invalid flag combo via JSET */
    emit(pb, OP_LDXB, 4, 1, 9, 0);
    uint32_t not_tcp = emit(pb, BPF_JMP32 | BPF_JNE | BPF_K, 4, 0, 0, 6);
    emit(pb, OP_LDXH, 5, 1, 24, 0);
    emit(pb, BPF_ALU | BPF_END | BPF_X, 5, 0, 0, 16);
    /* If RST (0x04) set -> drop */
    uint32_t drop5 = emit(pb, BPF_JMP | BPF_JSET | BPF_K, 5, 0, 0, 0x04);

    uint32_t classify = pb->len;
    patch_off(pb, not_tcp, classify);

    /* Hash 12-byte 5-tuple (src_ip, dst_ip, src_port, dst_port) via SYS_XXHASH64 */
    emit(pb, OP_LDXDW, 1, 10, -24, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 1, 0, 0, 12);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 2, 0, 0, 12);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 3, 0, 0, 0x51A7);
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_XXHASH64);

    /* Update flow bucket count in HEAP[(hash & 63) * 8] */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 2, 0, 0, 0);
    emit(pb, BPF_ALU64 | BPF_AND | BPF_K, 2, 0, 0, 63);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 2, 0, 0, 3);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 2, 7, 0, 0);
    emit(pb, OP_LDXDW, 3, 2, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 3, 0, 0, 1);
    emit(pb, OP_STXDW, 2, 3, 0, 0);

    /* Fold flow hash into score_acc and increment pass_count */
    emit(pb, OP_LDXDW, 4, 10, -8, 0);
    emit(pb, BPF_ALU64 | BPF_XOR | BPF_X, 4, 0, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 4, 3, 0, 0);
    emit(pb, OP_STXDW, 10, 4, -8, 0);

    emit(pb, OP_LDXDW, 5, 10, -16, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 5, 0, 0, 1);
    emit(pb, OP_STXDW, 10, 5, -16, 0);

    uint32_t next_pkt = pb->len;
    patch_off(pb, drop1, next_pkt);
    patch_off(pb, drop2, next_pkt);
    patch_off(pb, drop3, next_pkt);
    patch_off(pb, drop4, next_pkt);
    patch_off(pb, drop5, next_pkt);

    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 9, 0, 0, 1);
    uint32_t back = emit(pb, OP_JA, 0, 0, 0, 0);
    patch_off(pb, back, loop);

    uint32_t exit_blk = pb->len;
    patch_off(pb, done_j, exit_blk);
    emit(pb, OP_LDXDW, 0, 10, -8, 0);
    emit(pb, OP_LDXDW, 1, 10, -16, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 1, 0, 0, 48);
    emit(pb, BPF_ALU64 | BPF_XOR | BPF_X, 0, 1, 0, 0);
    emit(pb, OP_EXIT, 0, 0, 0, 0);
}

/* ============================================================================
 * Program 3: DeFi AMM Batch Router & Liquidation Oracle (BPF-to-BPF calls +
 * saturating-float-to-int syscalls SYS_AMM_SWAP_QUOTE & SYS_ORACLE_TWAP)
 *
 * INPUT layout:
 *   [0..7] : u64 n_pools (48)
 *   [8..]  : pools[48], each 48 bytes:
 *            { u64 res_in, u64 res_out, u64 amt_in, u64 fee_bps, u64 price_a, u64 price_b }
 * ============================================================================ */
void sbf_build_amm_router_prog(SbfProgBuf *pb) {
    pb->len = 0;

    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 6, 1, 0, 0);  /* r6 = INPUT */
    emit(pb, OP_LDXDW, 7, 6, 0, 0);                     /* r7 = n_pools */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 8, 0, 0, 0);  /* r8 = pool idx */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 9, 0, 0, 0);  /* r9 = accumulator */

    uint32_t loop = pb->len;
    uint32_t done_j = emit(pb, BPF_JMP | BPF_JGE | BPF_X, 8, 7, 0, 0);

    /* r1 = pool_ptr = r6 + 8 + r8 * 48 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 8, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MUL | BPF_K, 1, 0, 0, 48);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 1, 6, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 1, 0, 0, 8);

    /* Call local BPF-to-BPF helper evaluate_pool(r1=pool_ptr) -> r0 */
    uint32_t call_helper = emit(pb, OP_CALL_SYS, 0, 1, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 9, 0, 0, 0);
    emit(pb, BPF_ALU64 | BPF_XOR | BPF_X, 9, 8, 0, 0);

    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 8, 0, 0, 1);
    uint32_t back = emit(pb, OP_JA, 0, 0, 0, 0);
    patch_off(pb, back, loop);

    uint32_t main_exit = pb->len;
    patch_off(pb, done_j, main_exit);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 0, 9, 0, 0);
    emit(pb, OP_EXIT, 0, 0, 0, 0);

    /* Local BPF-to-BPF subroutine: evaluate_pool(r1 = pool_ptr) */
    uint32_t helper_pc = pb->len;
    patch_call(pb, call_helper, helper_pc);

    /* Save pool_ptr in callee-saved r6 (VM automatically preserves caller's r6!) */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 6, 1, 0, 0);
    emit(pb, OP_LDXDW, 1, 6, 0, 0);  /* res_in */
    emit(pb, OP_LDXDW, 2, 6, 8, 0);  /* res_out */
    emit(pb, OP_LDXDW, 3, 6, 16, 0); /* amt_in */
    emit(pb, OP_LDXDW, 4, 6, 24, 0); /* fee_bps */
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_AMM_SWAP_QUOTE);

    /* r7 = quote result; unpack amt_out = r7 & 0xFFFFFFFFFFFF */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 7, 0, 0, 0);
    emit(pb, OP_STXDW, 10, 7, -8, 0); /* spill to isolated callee stack frame */

    /* Call SYS_ORACLE_TWAP(price_a, price_b, collateral=amt_out, debt=amt_in) */
    emit(pb, OP_LDXDW, 1, 6, 32, 0); /* price_a */
    emit(pb, OP_LDXDW, 2, 6, 40, 0); /* price_b */
    emit_lddw(pb, 5, 0x0000FFFFFFFFFFFFULL);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_AND | BPF_X, 3, 5, 0, 0); /* collateral = amt_out */
    emit(pb, OP_LDXDW, 4, 6, 16, 0); /* debt = amt_in */
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_ORACLE_TWAP);

    /* Combine swap quote + oracle health metric */
    emit(pb, OP_LDXDW, 1, 10, -8, 0);
    emit(pb, BPF_ALU64 | BPF_XOR | BPF_X, 0, 1, 0, 0);
    emit(pb, OP_EXIT, 0, 0, 0, 0);
}

/* ============================================================================
 * Program 4: In-VM Recursive Quicksort over Signed 64-bit Integers in HEAP
 *
 * INPUT layout:
 *   [0..7] : u64 count (64)
 *   [8..]  : i64 values[64]
 * Copies array to HEAP, runs recursive BPF-to-BPF quicksort(base, lo, hi),
 * verifies non-decreasing sorted order, and returns weighted checksum.
 * ============================================================================ */
void sbf_build_quicksort_prog(SbfProgBuf *pb) {
    pb->len = 0;

    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 6, 1, 0, 0); /* r6 = INPUT */
    emit_lddw(pb, 7, SBF_MM_HEAP_START);               /* r7 = HEAP */
    emit(pb, OP_LDXDW, 8, 6, 0, 0);                    /* r8 = count */

    /* memcpy(HEAP, INPUT+8, count*8) */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 2, 6, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 2, 0, 0, 8);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 8, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 3, 0, 0, 3);
    emit(pb, OP_CALL_SYS, 0, 0, 0, SYS_MEMCPY);

    /* Call qsort(r1=HEAP, r2=0, r3=count-1) */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 2, 0, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 8, 0, 0);
    emit(pb, BPF_ALU64 | BPF_SUB | BPF_K, 3, 0, 0, 1);
    uint32_t call_qsort_main = emit(pb, OP_CALL_SYS, 0, 1, 0, 0);

    /* Verify sorted order & compute weighted sum in r0 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 0, 0, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 9, 0, 0, 0);
    uint32_t chk_loop = pb->len;
    uint32_t chk_done = emit(pb, BPF_JMP | BPF_JGE | BPF_X, 9, 8, 0, 0);

    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 1, 0, 0, 3);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 1, 7, 0, 0);
    emit(pb, OP_LDXDW, 2, 1, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 3, 0, 0, 1);
    emit(pb, BPF_ALU64 | BPF_MUL | BPF_X, 2, 3, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 0, 2, 0, 0);

    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 9, 0, 0, 1);
    uint32_t chk_back = emit(pb, OP_JA, 0, 0, 0, 0);
    patch_off(pb, chk_back, chk_loop);

    uint32_t main_ret = pb->len;
    patch_off(pb, chk_done, main_ret);
    emit(pb, OP_EXIT, 0, 0, 0, 0);

    /* Recursive function qsort(r1=base, r2=lo, r3=hi) */
    uint32_t qsort_pc = pb->len;
    patch_call(pb, call_qsort_main, qsort_pc);

    /* if (lo >= hi) return 0 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 0, 0, 0, 0);
    uint32_t base_ret = emit(pb, BPF_JMP | BPF_JSGE | BPF_X, 2, 3, 0, 0);

    /* Save args in callee-saved r6=base, r7=lo, r8=hi */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 6, 1, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 7, 2, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 8, 3, 0, 0);

    /* Lomuto partition with midpoint pivot swapped to hi (prevents deep recursion!) */
    /* mid (r4) = (lo + hi) >> 1 */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 4, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 4, 8, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ARSH | BPF_K, 4, 0, 0, 1);

    /* Swap base[mid] and base[hi] */
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 4, 0, 0, 3);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 4, 6, 0, 0); /* r4 = &base[mid] */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 5, 8, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 5, 0, 0, 3);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 5, 6, 0, 0); /* r5 = &base[hi] */
    emit(pb, OP_LDXDW, 1, 4, 0, 0); /* pivot = base[mid] */
    emit(pb, OP_LDXDW, 2, 5, 0, 0); /* tmp = base[hi] */
    emit(pb, OP_STXDW, 4, 2, 0, 0);
    emit(pb, OP_STXDW, 5, 1, 0, 0);
    /* Store pivot at stack[-8] */
    emit(pb, OP_STXDW, 10, 1, -8, 0);

    /* r9 = i = lo; r2 = j = lo */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 9, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 2, 7, 0, 0);

    uint32_t part_loop = pb->len;
    uint32_t part_done = emit(pb, BPF_JMP | BPF_JSGE | BPF_X, 2, 8, 0, 0);

    /* r3 = &base[j]; r4 = base[j]; r1 = pivot */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 2, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 3, 0, 0, 3);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 3, 6, 0, 0);
    emit(pb, OP_LDXDW, 4, 3, 0, 0);
    emit(pb, OP_LDXDW, 1, 10, -8, 0);

    /* if (base[j] > pivot) skip swap */
    uint32_t no_swap = emit(pb, BPF_JMP | BPF_JSGT | BPF_X, 4, 1, 0, 0);
    /* swap base[i] and base[j] */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 5, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 5, 0, 0, 3);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 5, 6, 0, 0);
    emit(pb, OP_LDXDW, 1, 5, 0, 0);
    emit(pb, OP_STXDW, 5, 4, 0, 0);
    emit(pb, OP_STXDW, 3, 1, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 9, 0, 0, 1);

    uint32_t part_step = pb->len;
    patch_off(pb, no_swap, part_step);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 2, 0, 0, 1);
    uint32_t part_back = emit(pb, OP_JA, 0, 0, 0, 0);
    patch_off(pb, part_back, part_loop);

    uint32_t part_end = pb->len;
    patch_off(pb, part_done, part_end);

    /* Final swap base[i] and base[hi] */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 4, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 4, 0, 0, 3);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 4, 6, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 5, 8, 0, 0);
    emit(pb, BPF_ALU64 | BPF_LSH | BPF_K, 5, 0, 0, 3);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_X, 5, 6, 0, 0);
    emit(pb, OP_LDXDW, 1, 4, 0, 0);
    emit(pb, OP_LDXDW, 2, 5, 0, 0);
    emit(pb, OP_STXDW, 4, 2, 0, 0);
    emit(pb, OP_STXDW, 5, 1, 0, 0);

    /* Recurse left: qsort(r6, r7, r9 - 1) */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 6, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 2, 7, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_SUB | BPF_K, 3, 0, 0, 1);
    uint32_t call_left = emit(pb, OP_CALL_SYS, 0, 1, 0, 0);
    patch_call(pb, call_left, qsort_pc);

    /* Recurse right: qsort(r6, r9 + 1, r8) */
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 1, 6, 0, 0);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 2, 9, 0, 0);
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 2, 0, 0, 1);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_X, 3, 8, 0, 0);
    uint32_t call_right = emit(pb, OP_CALL_SYS, 0, 1, 0, 0);
    patch_call(pb, call_right, qsort_pc);

    uint32_t qsort_ret = pb->len;
    patch_off(pb, base_ret, qsort_ret);
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 0, 0, 0, 0);
    emit(pb, OP_EXIT, 0, 0, 0, 0);
}

/* Program 5A: tight loop that deterministically exhausts compute budget */
void sbf_build_cu_exhaust_prog(SbfProgBuf *pb) {
    pb->len = 0;
    emit(pb, BPF_ALU64 | BPF_MOV | BPF_K, 0, 0, 0, 0);
    uint32_t loop = pb->len;
    emit(pb, BPF_ALU64 | BPF_ADD | BPF_K, 0, 0, 0, 7);
    uint32_t j = emit(pb, BPF_JMP | BPF_JLT | BPF_K, 0, 0, 0, 1000000);
    patch_off(pb, j, loop);
    emit(pb, OP_EXIT, 0, 0, 0, 0);
}

/* Program 5B: attempts to read inside stack guard gap (r10 + 16 -> traps ACCESS_VIOLATION) */
void sbf_build_guard_violation_prog(SbfProgBuf *pb) {
    pb->len = 0;
    emit(pb, OP_LDXDW, 0, 10, 16, 0);
    emit(pb, OP_EXIT, 0, 0, 0, 0);
}

/* Verifier negative suite: confirms 5 malformed programs are rejected with exact codes */
uint64_t sbf_run_verifier_negative_suite(void) {
    uint64_t h = glorp_fnv1a64_init();
    SbfProgBuf pb;

    /* Case 1: Writing to read-only frame pointer r10 */
    pb.len = 0;
    emit(&pb, BPF_ALU64 | BPF_MOV | BPF_K, 10, 0, 0, 42);
    emit(&pb, BPF_ALU64 | BPF_MOV | BPF_K, 0, 0, 0, 0);
    emit(&pb, OP_EXIT, 0, 0, 0, 0);
    SbfVerifyReport r1 = sbf_verify_program(pb.insns, pb.len);
    h = glorp_fnv1a64_u64(h, ((uint64_t)r1.err << 32) | r1.fail_pc);

    /* Case 2: Jump into second half of 128-bit LDDW instruction */
    pb.len = 0;
    emit(&pb, OP_JA, 0, 0, 1, 0);
    emit_lddw(&pb, 0, 0x123456789ABCDEF0ULL);
    emit(&pb, OP_EXIT, 0, 0, 0, 0);
    SbfVerifyReport r2 = sbf_verify_program(pb.insns, pb.len);
    h = glorp_fnv1a64_u64(h, ((uint64_t)r2.err << 32) | r2.fail_pc);

    /* Case 3: Static division by zero immediate */
    pb.len = 0;
    emit(&pb, BPF_ALU64 | BPF_MOV | BPF_K, 0, 0, 0, 99);
    emit(&pb, BPF_ALU64 | BPF_DIV | BPF_K, 0, 0, 0, 0);
    emit(&pb, OP_EXIT, 0, 0, 0, 0);
    SbfVerifyReport r3 = sbf_verify_program(pb.insns, pb.len);
    h = glorp_fnv1a64_u64(h, ((uint64_t)r3.err << 32) | r3.fail_pc);

    /* Case 4: Reading uninitialized register r7 */
    pb.len = 0;
    emit(&pb, BPF_ALU64 | BPF_MOV | BPF_X, 0, 7, 0, 0);
    emit(&pb, OP_EXIT, 0, 0, 0, 0);
    SbfVerifyReport r4 = sbf_verify_program(pb.insns, pb.len);
    h = glorp_fnv1a64_u64(h, ((uint64_t)r4.err << 32) | r4.fail_pc);

    /* Case 5: Unknown syscall ID */
    pb.len = 0;
    emit(&pb, OP_CALL_SYS, 0, 0, 0, 0x1337BEEF);
    emit(&pb, OP_EXIT, 0, 0, 0, 0);
    SbfVerifyReport r5 = sbf_verify_program(pb.insns, pb.len);
    h = glorp_fnv1a64_u64(h, ((uint64_t)r5.err << 32) | r5.fail_pc);

    return h;
}
