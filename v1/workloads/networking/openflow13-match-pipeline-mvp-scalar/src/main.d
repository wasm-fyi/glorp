module main;

import of13_types;
import oxm_parser;
import pipeline;
import corpus;

extern (C) @nogc nothrow:

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private ulong fnvMix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

ulong benchmark() {
    glorp_heap_reset();

    OfSwitch* sw = cast(OfSwitch*)glorp_malloc(OfSwitch.sizeof);
    memset(sw, 0, OfSwitch.sizeof);
    ubyte* wireBuf = cast(ubyte*)glorp_malloc(32768);
    // Use memory64 64-bit arena metadata buffer to exercise wasm64 pointer/index paths
    ulong* mem64Stats = cast(ulong*)glorp_malloc(256 * ulong.sizeof);
    memset(mem64Stats, 0, 256 * ulong.sizeof);

    ulong acc = 14695981039346656037UL;
    ulong rng = 0x243f6a8885a308d3UL;

    for (uint epoch = 0; epoch < 4; epoch++) {
        memset(sw, 0, OfSwitch.sizeof);
        sw.pipeline_digest = 14695981039346656037UL;
        installSwitchPipeline(sw, wireBuf, 32768, epoch);

        for (uint p = 0; p < 512; p++) {
            ulong r = splitmix64(&rng);
            PacketCtx pkt;
            memset(&pkt, 0, PacketCtx.sizeof);
            pkt.in_port = cast(uint)((r % 9u) + 1u); // port 9 hits table-0 miss -> controller
            pkt.tunnel_id = (pkt.in_port > 4 && pkt.in_port <= 8) ? (5000UL + (p % 8u)) : 0UL;
            pkt.eth_dst = 0x001122330000UL | (p & 0xFF);
            pkt.eth_src = 0x665544330000UL | ((r >> 8) & 0xFF);
            pkt.eth_type = ((p % 17u) == 0u) ? 0x0806 : 0x0800; // ARP vs IPv4
            pkt.vlan_vid = ((p % 3u) == 0u) ? 0 : cast(ushort)(OFPVID_PRESENT | (10u + (p % 8u)));
            pkt.vlan_pcp = cast(ubyte)(p & 7u);
            pkt.ip_dscp = cast(ubyte)((r >> 16) & 0x3Fu);
            pkt.ip_proto = ((p % 4u) == 0u) ? 17 : 6;
            pkt.nw_ttl = ((p % 31u) == 0u) ? 1 : 64; // TTL=1 triggers DEC_NW_TTL drop!
            pkt.ipv4_src = (10u << 24) | (1u << 16) | (cast(uint)(p & 0xFFu));
            pkt.ipv4_dst = (10u << 24) | ((20u + (p % 26u)) << 16) | 0x0102u;
            ushort[6] ports = [80, 443, 23, 445, 8443, 22];
            pkt.tcp_src = cast(ushort)(32768u + (p & 0x3FFu));
            pkt.tcp_dst = ports[(p + epoch) % 6u];
            pkt.udp_src = pkt.tcp_src;
            pkt.udp_dst = 443;
            pkt.pkt_bytes = 64u + cast(uint)(r & 0x3FFu);

            processPacket(sw, &pkt);
            mem64Stats[(p & 255u)] ^= pkt.egress_port | (cast(ulong)pkt.queue_id << 32);
        }

        acc = fnvMix(acc, sw.total_pkts);
        acc = fnvMix(acc, sw.forwarded_pkts);
        acc = fnvMix(acc, sw.dropped_pkts);
        acc = fnvMix(acc, sw.controller_pkts);
        acc = fnvMix(acc, sw.flow_mods_applied);
        acc = fnvMix(acc, sw.pipeline_digest);
        for (uint t = 0; t < NUM_TABLES; t++) {
            acc = fnvMix(acc, sw.tables[t].lookup_hits);
            acc = fnvMix(acc, sw.tables[t].table_misses);
        }
    }

    acc = fnvMix(acc, XXH64(mem64Stats, 256 * ulong.sizeof, acc));
    return acc;
}
