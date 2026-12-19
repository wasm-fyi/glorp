module main;
import ndp_types;
import ndp_fsm;

fn ulong fnv1a_mix(ulong h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 0x100000001b3;
    }
    return h;
}

fn ulong fnv1a_u64(ulong h, ulong v) {
    return (h ^ v) * 0x100000001b3;
}

fn void write_u16_be(char* p, ushort v) {
    p[0] = (char)(v >> 8);
    p[1] = (char)(v & 0xff);
}

fn void write_u32_be(char* p, uint v) {
    p[0] = (char)((v >> 24) & 0xff);
    p[1] = (char)((v >> 16) & 0xff);
    p[2] = (char)((v >> 8) & 0xff);
    p[3] = (char)(v & 0xff);
}

fn void finalize_checksum(char* src_ip, char* dst_ip, char* icmp, usz len) {
    icmp[2] = 0;
    icmp[3] = 0;
    ushort c = ndp_fsm::compute_icmpv6_checksum(src_ip, dst_ip, icmp, len);
    write_u16_be(icmp + 2, c);
}

fn usz build_ns(char* src_ip, char* dst_ip, char* target, char* slla, bool include_slla, char* icmp) {
    for (usz i = 0; i < 24; i++) icmp[i] = 0;
    icmp[0] = ndp_types::NDP_NS;
    for (usz i = 0; i < 16; i++) icmp[8 + i] = target[i];
    usz len = 24;
    if (include_slla) {
        icmp[24] = ndp_types::OPT_SLLA;
        icmp[25] = 1;
        for (usz i = 0; i < 6; i++) icmp[26 + i] = slla[i];
        len = 32;
    }
    finalize_checksum(src_ip, dst_ip, icmp, len);
    return len;
}

fn usz build_na(char* src_ip, char* dst_ip, char flags, char* target, char* tlla, char* icmp) {
    for (usz i = 0; i < 32; i++) icmp[i] = 0;
    icmp[0] = ndp_types::NDP_NA;
    icmp[4] = flags;
    for (usz i = 0; i < 16; i++) icmp[8 + i] = target[i];
    icmp[24] = ndp_types::OPT_TLLA;
    icmp[25] = 1;
    for (usz i = 0; i < 6; i++) icmp[26 + i] = tlla[i];
    finalize_checksum(src_ip, dst_ip, icmp, 32);
    return 32;
}

fn usz build_ra(char* src_ip, char* dst_ip, char* slla, char* prefix, uint mtu, char* rdnss, char* icmp) {
    for (usz i = 0; i < 88; i++) icmp[i] = 0;
    icmp[0] = ndp_types::NDP_RA;
    icmp[4] = 64;     // cur hop limit
    icmp[5] = 0x40;   // O-flag
    write_u16_be(icmp + 6, 1800);
    write_u32_be(icmp + 8, 30000);
    write_u32_be(icmp + 12, 1000);

    // Option 1: SLLA (8 bytes at 16)
    icmp[16] = ndp_types::OPT_SLLA;
    icmp[17] = 1;
    for (usz i = 0; i < 6; i++) icmp[18 + i] = slla[i];

    // Option 2: Prefix Information (32 bytes at 24)
    icmp[24] = ndp_types::OPT_PREFIX_INFO;
    icmp[25] = 4;
    icmp[26] = 64;    // /64
    icmp[27] = 0xc0;  // L=1, A=1
    write_u32_be(icmp + 28, 86400);
    write_u32_be(icmp + 32, 14400);
    for (usz i = 0; i < 16; i++) icmp[40 + i] = prefix[i];

    // Option 3: MTU (8 bytes at 56)
    icmp[56] = ndp_types::OPT_MTU;
    icmp[57] = 1;
    write_u32_be(icmp + 60, mtu);

    // Option 4: RDNSS (24 bytes at 64)
    icmp[64] = ndp_types::OPT_RDNSS;
    icmp[65] = 3;
    write_u32_be(icmp + 68, 3600);
    for (usz i = 0; i < 16; i++) icmp[72 + i] = rdnss[i];

    finalize_checksum(src_ip, dst_ip, icmp, 88);
    return 88;
}

NdpContext g_ctx;
NdpParsed g_parsed;

fn ulong benchmark() @export("benchmark") {
    ndp_fsm::ndp_ctx_init(&g_ctx);
    ulong checksum = 0xcbf29ce484222325;

    char[16] unspec = { 0,0,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,0 };
    char[16] all_nodes = { 0xff,0x02,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,1 };
    char[16] router_ll = { 0xfe,0x80,0,0, 0,0,0,0, 0,0,0,0, 0,0,0,1 };
    char[16] host_a = { 0xfe,0x80,0,0, 0,0,0,0, 0x02,0x11,0x22,0xff, 0xfe,0x33,0x44,0x01 };
    char[16] host_b = { 0xfe,0x80,0,0, 0,0,0,0, 0x02,0x11,0x22,0xff, 0xfe,0x33,0x44,0x02 };
    char[16] prefix1 = { 0x20,0x01,0x0d,0xb8, 0x00,0x01,0x00,0x00, 0,0,0,0, 0,0,0,0 };
    char[16] dns_ip = { 0x20,0x01,0x0d,0xb8, 0x00,0x01,0x00,0x00, 0,0,0,0, 0,0,0,0x53 };

    char[6] r_mac  = { 0x00, 0x1a, 0x2b, 0x3c, 0x4d, 0x01 };
    char[6] a_mac1 = { 0x02, 0x11, 0x22, 0x33, 0x44, 0x01 };
    char[6] a_mac2 = { 0x02, 0x11, 0x22, 0x33, 0x44, 0x99 };
    char[6] b_mac  = { 0x02, 0x11, 0x22, 0x33, 0x44, 0x02 };

    // Register 2 DAD tentative addresses: host_a succeeds, host_b collides
    ndp_fsm::ndp_register_dad(&g_ctx, &host_a[0]);
    ndp_fsm::ndp_register_dad(&g_ctx, &host_b[0]);

    char[128] pkt;

    // 1. Conflicting DAD NS for host_b from unspecified ::
    usz l1 = build_ns(&unspec[0], &all_nodes[0], &host_b[0], &b_mac[0], false, &pkt[0]);
    if (ndp_fsm::ndp_process_packet(&g_ctx, &unspec[0], &all_nodes[0], 255, &pkt[0], l1, &g_parsed) != NdpError.OK) return 0;

    // Advance 3 ticks -> host_a becomes PREFERRED, host_b stays DUPLICATE
    ndp_fsm::ndp_advance_tick(&g_ctx, 3);
    if (g_ctx.dad_addrs[0].state != DadState.PREFERRED || g_ctx.dad_addrs[1].state != DadState.DUPLICATE) return 0;

    // 2. Run 200 rounds of RA SLAAC updates, NS/NA neighbor transitions, and adversarial checks
    for (int round = 0; round < 200; round++) {
        char[16] pfx = prefix1;
        pfx[7] = (char)(round & 3);
        usz lra = build_ra(&router_ll[0], &all_nodes[0], &r_mac[0], &pfx[0], (uint)(1500 - (round & 3) * 20), &dns_ip[0], &pkt[0]);
        if (ndp_fsm::ndp_process_packet(&g_ctx, &router_ll[0], &all_nodes[0], 255, &pkt[0], lra, &g_parsed) != NdpError.OK) return 0;
        checksum = fnv1a_u64(checksum, (ulong)g_parsed.prefix_count);
        checksum = fnv1a_u64(checksum, (ulong)g_parsed.mtu);

        char[16] peer = host_a;
        peer[15] = (char)(10 + (round & 15));
        char[6] pmac = ((round & 7) == 5) ? a_mac2 : a_mac1;
        pmac[5] = (char)(10 + (round & 15));

        usz lns = build_ns(&peer[0], &host_a[0], &host_a[0], &pmac[0], true, &pkt[0]);
        if (ndp_fsm::ndp_process_packet(&g_ctx, &peer[0], &host_a[0], 255, &pkt[0], lns, &g_parsed) != NdpError.OK) return 0;

        char na_flags = ((round & 3) == 0) ? (char)0x60 : (char)0x40; // S+O vs S only
        usz lna = build_na(&peer[0], &host_a[0], na_flags, &peer[0], &pmac[0], &pkt[0]);
        if (ndp_fsm::ndp_process_packet(&g_ctx, &peer[0], &host_a[0], 255, &pkt[0], lna, &g_parsed) != NdpError.OK) return 0;

        // Periodic invalid hop limit (64 != 255) & bad checksum rejections
        if ((round & 15) == 0) {
            NdpError herr = ndp_fsm::ndp_process_packet(&g_ctx, &peer[0], &host_a[0], 64, &pkt[0], lna, &g_parsed);
            if (herr != NdpError.BAD_HOP_LIMIT) return 0;
            pkt[10] ^= 0x01;
            NdpError cerr = ndp_fsm::ndp_process_packet(&g_ctx, &peer[0], &host_a[0], 255, &pkt[0], lna, &g_parsed);
            if (cerr != NdpError.BAD_CHECKSUM) return 0;
            checksum = fnv1a_u64(checksum, ((ulong)herr << 8) | (ulong)cerr);
        }

        ndp_fsm::ndp_advance_tick(&g_ctx, 5);
    }

    checksum = fnv1a_u64(checksum, (ulong)g_ctx.packets_accepted);
    checksum = fnv1a_u64(checksum, (ulong)g_ctx.packets_rejected);
    checksum = fnv1a_u64(checksum, (ulong)g_ctx.dad_conflicts);
    checksum = fnv1a_u64(checksum, (ulong)g_ctx.slaac_count);
    checksum = fnv1a_u64(checksum, (ulong)g_ctx.link_mtu);
    for (usz i = 0; i < ndp_types::MAX_NEIGHBORS; i++) {
        NeighborEntry* ne = &g_ctx.neighbors[i];
        if (ne.state != NeighborState.FREE) {
            checksum = fnv1a_u64(checksum, (ulong)ne.state);
            checksum = fnv1a_mix(checksum, &ne.ip[0], 16);
            checksum = fnv1a_mix(checksum, &ne.ll_addr[0], 6);
        }
    }

    return checksum;
}
