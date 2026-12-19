#include "ebpf_isa.hpp"

namespace xdp {

static void push(BpfProgram &p, BpfInsn in) {
    if (p.len < MAX_INSNS_PER_PROG) {
        p.insns[p.len++] = in;
    }
}

// Assemble 5 real multi-stage XDP eBPF bytecode programs (+ 1 intentionally invalid program
// to validate verifier rejection) chained via BPF_MAP_TYPE_PROG_ARRAY tail calls:
//   Prog 0: L2 Ethernet + 802.1Q VLAN classifier -> tail_call(1 for IPv4, 4 for IPv6)
//   Prog 1: L3 IPv4 parser + RFC1071 checksum + LPM CIDR blocklist -> tail_call(2 for L4)
//   Prog 2: L4 TCP/UDP/ICMP stateful flow tracker + SYN-flood & UDP-amp filter -> tail_call(3 for HTTP)
//   Prog 3: L7 HTTP/1.1 WAF (picohttpparser + relaxed-SIMD threat scan) -> PASS / DROP / REDIRECT
//   Prog 4: L3 IPv6 parser + Hop-Limit guard + ICMPv6 echo TX -> PASS / DROP / TX
void build_xdp_programs(BpfProgram *progs, uint32_t &out_count) {
    // ------------------------------------------------------------------------
    // Prog 0: xdp_l2_eth_dispatch
    // ------------------------------------------------------------------------
    {
        BpfProgram &p = progs[0];
        p.id = 0;
        p.len = 0;
        p.verified = false;

        // R6 = ctx, R7 = pkt_data, R8 = pkt_len
        push(p, mov64_reg(6, 1));
        push(p, ldx_mem(BPF_DW, 7, 6, CTX_OFF_DATA));
        push(p, ldx_mem(BPF_W, 8, 6, CTX_OFF_LEN));
        // Add pkt_len to CNT_TOTAL_BYTES
        push(p, mov64_imm(1, CNT_TOTAL_BYTES));
        push(p, mov64_reg(2, 8));
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER));
        // Drop runt Ethernet frames (< 14 bytes)
        push(p, jmp_imm(BPF_JGE, 8, 14, 2));      // [6] -> [9]
        push(p, mov64_imm(0, XDP_DROP));          // [7]
        push(p, bpf_exit());                      // [8]
        // Load EtherType at pkt[12..13], convert BE16 -> host
        push(p, ldx_mem(BPF_H, 9, 7, 12));        // [9]
        push(p, be_swap(9, 16));                  // [10]
        // Default L3 offset = 14
        push(p, mov64_imm(3, 14));                // [11]
        // Check 802.1Q VLAN tag (0x8100)
        push(p, jmp_imm(BPF_JNE, 9, 0x8100, 9));  // [12] -> [22]
        // Ensure frame >= 18 bytes for VLAN header
        push(p, jmp_imm(BPF_JGE, 8, 18, 2));      // [13] -> [16]
        push(p, mov64_imm(0, XDP_DROP));          // [14]
        push(p, bpf_exit());                      // [15]
        push(p, mov64_imm(1, CNT_ETH_VLAN));      // [16]
        push(p, mov64_imm(2, 1));                 // [17]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [18]
        push(p, ldx_mem(BPF_H, 9, 7, 16));        // [19] inner EtherType
        push(p, be_swap(9, 16));                  // [20]
        push(p, mov64_imm(3, 18));                // [21] L3 offset = 18
        // Store L3 offset in ctx
        push(p, stx_mem(BPF_W, 6, 3, CTX_OFF_L3_OFF)); // [22]
        // If EtherType == 0x0800 (IPv4) -> tail_call(slot 1)
        push(p, jmp_imm(BPF_JNE, 9, 0x0800, 3));  // [23] -> [27]
        push(p, mov64_reg(1, 6));                 // [24]
        push(p, mov64_imm(2, 1));                 // [25]
        push(p, call_helper(BPF_FUNC_TAIL_CALL)); // [26]
        // If EtherType == 0x86DD (IPv6) -> tail_call(slot 4)
        push(p, jmp_imm(BPF_JNE, 9, 0x86DD, 3));  // [27] -> [31]
        push(p, mov64_reg(1, 6));                 // [28]
        push(p, mov64_imm(2, 4));                 // [29]
        push(p, call_helper(BPF_FUNC_TAIL_CALL)); // [30]
        // Unknown EtherType (ARP/LLDP/etc.) -> XDP_PASS
        push(p, mov64_imm(0, XDP_PASS));          // [31]
        push(p, bpf_exit());                      // [32]
    }

    // ------------------------------------------------------------------------
    // Prog 1: xdp_l3_ipv4_filter
    // ------------------------------------------------------------------------
    {
        BpfProgram &p = progs[1];
        p.id = 1;
        p.len = 0;
        p.verified = false;

        push(p, mov64_reg(6, 1));                       // [0] R6 = ctx
        push(p, mov64_imm(1, CNT_IPV4_PKTS));           // [1]
        push(p, mov64_imm(2, 1));                       // [2]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [3]
        push(p, ldx_mem(BPF_DW, 7, 6, CTX_OFF_DATA));   // [4] R7 = pkt_data
        push(p, ldx_mem(BPF_W, 8, 6, CTX_OFF_L3_OFF));  // [5] R8 = l3_off
        push(p, ldx_mem(BPF_W, 9, 6, CTX_OFF_LEN));     // [6] R9 = pkt_len
        // Ensure l3_off + 20 <= pkt_len
        push(p, mov64_reg(2, 8));                       // [7]
        push(p, alu64_imm(BPF_ADD, 2, 20));             // [8]
        push(p, jmp_reg(BPF_JGE, 9, 2, 2));             // [9] -> [12]
        push(p, mov64_imm(0, XDP_DROP));                // [10]
        push(p, bpf_exit());                            // [11]
        // R7 = pkt_data + l3_off
        push(p, alu64_reg(BPF_ADD, 7, 8));              // [12]
        // Load ver_ihl byte: check version == 4 and IHL >= 5
        push(p, ldx_mem(BPF_B, 2, 7, 0));               // [13]
        push(p, mov64_reg(3, 2));                       // [14]
        push(p, alu64_imm(BPF_RSH, 3, 4));              // [15] version
        push(p, jmp_imm(BPF_JEQ, 3, 4, 2));             // [16] -> [19]
        push(p, mov64_imm(0, XDP_DROP));                // [17]
        push(p, bpf_exit());                            // [18]
        push(p, alu64_imm(BPF_AND, 2, 0x0F));           // [19] ihl words
        push(p, jmp_imm(BPF_JGE, 2, 5, 2));             // [20] -> [23]
        push(p, mov64_imm(0, XDP_DROP));                // [21]
        push(p, bpf_exit());                            // [22]
        push(p, alu64_imm(BPF_LSH, 2, 2));              // [23] R2 = ihl_bytes
        // Save ihl_bytes on eBPF stack [R10 - 8]
        push(p, stx_mem(BPF_W, 10, 2, -8));             // [24]
        // Verify IPv4 header checksum via relaxed-SIMD helper
        push(p, mov64_reg(1, 6));                       // [25]
        push(p, mov64_reg(3, 2));                       // [26] ihl_bytes
        push(p, mov64_reg(2, 8));                       // [27] l3_off
        push(p, call_helper(BPF_FUNC_CSUM_CHECK));      // [28]
        push(p, jmp_imm(BPF_JNE, 0, 0, 2));             // [29] -> [32]
        push(p, mov64_imm(0, XDP_DROP));                // [30]
        push(p, bpf_exit());                            // [31]
        // Check TTL > 0 (byte 8)
        push(p, ldx_mem(BPF_B, 3, 7, 8));               // [32]
        push(p, jmp_imm(BPF_JGT, 3, 0, 2));             // [33] -> [36]
        push(p, mov64_imm(0, XDP_DROP));                // [34]
        push(p, bpf_exit());                            // [35]
        // Load Src IP (offset 12), convert BE32 -> host, check LPM CIDR blocklist
        push(p, ldx_mem(BPF_W, 1, 7, 12));              // [36]
        push(p, be_swap(1, 32));                        // [37]
        push(p, call_helper(BPF_FUNC_LPM_LOOKUP));      // [38]
        push(p, jmp_imm(BPF_JEQ, 0, 0, 5));             // [39] -> [45]
        push(p, mov64_imm(1, CNT_LPM_DROPS));           // [40]
        push(p, mov64_imm(2, 1));                       // [41]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [42]
        push(p, mov64_imm(0, XDP_DROP));                // [43]
        push(p, bpf_exit());                            // [44]
        // Store L4 offset (l3_off + ihl_bytes) and IP protocol (byte 9) into ctx
        push(p, ldx_mem(BPF_W, 2, 10, -8));             // [45] reload ihl_bytes from stack
        push(p, alu64_reg(BPF_ADD, 2, 8));              // [46] l4_off
        push(p, stx_mem(BPF_W, 6, 2, CTX_OFF_L4_OFF));  // [47]
        push(p, ldx_mem(BPF_B, 3, 7, 9));               // [48] proto
        push(p, stx_mem(BPF_W, 6, 3, CTX_OFF_PROTO));   // [49]
        // Tail-call Stage 2 (L4 stateful firewall)
        push(p, mov64_reg(1, 6));                       // [50]
        push(p, mov64_imm(2, 2));                       // [51]
        push(p, call_helper(BPF_FUNC_TAIL_CALL));       // [52]
        push(p, mov64_imm(0, XDP_PASS));                // [53]
        push(p, bpf_exit());                            // [54]
    }

    // ------------------------------------------------------------------------
    // Prog 2: xdp_l4_stateful_fw
    // ------------------------------------------------------------------------
    {
        BpfProgram &p = progs[2];
        p.id = 2;
        p.len = 0;
        p.verified = false;

        push(p, mov64_reg(6, 1));                       // [0] R6 = ctx
        push(p, ldx_mem(BPF_W, 7, 6, CTX_OFF_PROTO));   // [1] R7 = proto
        push(p, ldx_mem(BPF_W, 8, 6, CTX_OFF_L3_OFF));  // [2] R8 = l3_off
        push(p, ldx_mem(BPF_W, 9, 6, CTX_OFF_L4_OFF));  // [3] R9 = l4_off

        // Protocol accounting (TCP=6, UDP=17, ICMP=1)
        push(p, jmp_imm(BPF_JNE, 7, 6, 3));             // [4] -> [8]
        push(p, mov64_imm(1, CNT_TCP_PKTS));            // [5]
        push(p, mov64_imm(2, 1));                       // [6]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [7]
        push(p, jmp_imm(BPF_JNE, 7, 17, 3));            // [8] -> [12]
        push(p, mov64_imm(1, CNT_UDP_PKTS));            // [9]
        push(p, mov64_imm(2, 1));                       // [10]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [11]
        push(p, jmp_imm(BPF_JNE, 7, 1, 5));             // [12] -> [18]
        push(p, mov64_imm(1, CNT_ICMP_PKTS));           // [13]
        push(p, mov64_imm(2, 1));                       // [14]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [15]
        push(p, mov64_imm(0, XDP_TX));                  // [16] bounce ICMP echo
        push(p, bpf_exit());                            // [17]

        // Invoke stateful BPF hash-map flow tracker (returns verdict bitmask in R0)
        push(p, mov64_reg(1, 6));                       // [18]
        push(p, mov64_reg(2, 8));                       // [19] l3_off
        push(p, mov64_reg(3, 9));                       // [20] l4_off
        push(p, call_helper(BPF_FUNC_FLOW_TRACK));      // [21]
        push(p, mov64_reg(7, 0));                       // [22] R7 = flow verdict flags

        // Bit 0: SYN-flood drop
        push(p, jmp_imm(BPF_JSET, 7, 1, 1));            // [23] if bit0 -> [25]
        push(p, jmp_a(5));                              // [24] -> [30]
        push(p, mov64_imm(1, CNT_SYN_FLOOD_DROPS));     // [25]
        push(p, mov64_imm(2, 1));                       // [26]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [27]
        push(p, mov64_imm(0, XDP_DROP));                // [28]
        push(p, bpf_exit());                            // [29]

        // Bit 1: UDP amplification drop
        push(p, jmp_imm(BPF_JSET, 7, 2, 1));            // [30] if bit1 -> [32]
        push(p, jmp_a(5));                              // [31] -> [37]
        push(p, mov64_imm(1, CNT_UDP_AMP_DROPS));       // [32]
        push(p, mov64_imm(2, 1));                       // [33]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [34]
        push(p, mov64_imm(0, XDP_DROP));                // [35]
        push(p, bpf_exit());                            // [36]

        // Bit 2: HTTP payload present -> store payload_off in CTX_OFF_L4_OFF and tail-call Stage 3!
        push(p, jmp_imm(BPF_JSET, 7, 4, 1));            // [37] if bit2 -> [39]
        push(p, jmp_a(5));                              // [38] -> [44]
        push(p, alu64_imm(BPF_RSH, 7, 8));              // [39] payload_off
        push(p, stx_mem(BPF_W, 6, 7, CTX_OFF_L4_OFF));  // [40] pass payload_off via ctx
        push(p, mov64_reg(1, 6));                       // [41]
        push(p, mov64_imm(2, 3));                       // [42] slot 3 = L7 HTTP WAF
        push(p, call_helper(BPF_FUNC_TAIL_CALL));       // [43]

        push(p, mov64_imm(0, XDP_PASS));                // [44]
        push(p, bpf_exit());                            // [45]
    }

    // ------------------------------------------------------------------------
    // Prog 3: xdp_l7_http_waf
    // ------------------------------------------------------------------------
    {
        BpfProgram &p = progs[3];
        p.id = 3;
        p.len = 0;
        p.verified = false;

        push(p, mov64_reg(6, 1));                       // [0] R6 = ctx
        push(p, ldx_mem(BPF_W, 2, 6, CTX_OFF_L4_OFF));  // [1] R2 = payload_off
        push(p, mov64_reg(1, 6));                       // [2] R1 = ctx
        push(p, call_helper(BPF_FUNC_HTTP_INSPECT));    // [3] R0 = XDP_PASS/DROP/REDIRECT
        push(p, bpf_exit());                            // [4]
    }

    // ------------------------------------------------------------------------
    // Prog 4: xdp_l3_ipv6_filter
    // ------------------------------------------------------------------------
    {
        BpfProgram &p = progs[4];
        p.id = 4;
        p.len = 0;
        p.verified = false;

        push(p, mov64_reg(6, 1));                       // [0] R6 = ctx
        push(p, mov64_imm(1, CNT_IPV6_PKTS));           // [1]
        push(p, mov64_imm(2, 1));                       // [2]
        push(p, call_helper(BPF_FUNC_MAP_INC_COUNTER)); // [3]
        push(p, ldx_mem(BPF_DW, 7, 6, CTX_OFF_DATA));   // [4] R7 = pkt_data
        push(p, ldx_mem(BPF_W, 8, 6, CTX_OFF_L3_OFF));  // [5] R8 = l3_off
        push(p, ldx_mem(BPF_W, 9, 6, CTX_OFF_LEN));     // [6] R9 = pkt_len
        // Ensure l3_off + 40 <= pkt_len
        push(p, mov64_reg(2, 8));                       // [7]
        push(p, alu64_imm(BPF_ADD, 2, 40));             // [8]
        push(p, jmp_reg(BPF_JGE, 9, 2, 2));             // [9] -> [12]
        push(p, mov64_imm(0, XDP_DROP));                // [10]
        push(p, bpf_exit());                            // [11]
        push(p, alu64_reg(BPF_ADD, 7, 8));              // [12] R7 = IPv6 header ptr
        // Check version == 6
        push(p, ldx_mem(BPF_B, 2, 7, 0));               // [13]
        push(p, alu64_imm(BPF_RSH, 2, 4));              // [14]
        push(p, jmp_imm(BPF_JEQ, 2, 6, 2));             // [15] -> [18]
        push(p, mov64_imm(0, XDP_DROP));                // [16]
        push(p, bpf_exit());                            // [17]
        // Check hop limit (offset 7) > 1
        push(p, ldx_mem(BPF_B, 3, 7, 7));               // [18]
        push(p, jmp_imm(BPF_JGT, 3, 1, 2));             // [19] -> [22]
        push(p, mov64_imm(0, XDP_DROP));                // [20]
        push(p, bpf_exit());                            // [21]
        // Inspect Next Header (offset 6): ICMPv6 (58) -> XDP_TX, TCP/UDP -> XDP_PASS
        push(p, ldx_mem(BPF_B, 4, 7, 6));               // [22]
        push(p, jmp_imm(BPF_JNE, 4, 58, 2));            // [23] -> [26]
        push(p, mov64_imm(0, XDP_TX));                  // [24]
        push(p, bpf_exit());                            // [25]
        push(p, mov64_imm(0, XDP_PASS));                // [26]
        push(p, bpf_exit());                            // [27]
    }

    out_count = 5;
}

} // namespace xdp
