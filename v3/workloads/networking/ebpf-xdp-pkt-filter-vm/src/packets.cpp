#include "ebpf_isa.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

namespace xdp {

static inline void put_be16(uint8_t *p, uint16_t v) {
    p[0] = static_cast<uint8_t>(v >> 8);
    p[1] = static_cast<uint8_t>(v & 0xFF);
}

static inline void put_be32(uint8_t *p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v >> 24);
    p[1] = static_cast<uint8_t>((v >> 16) & 0xFF);
    p[2] = static_cast<uint8_t>((v >> 8) & 0xFF);
    p[3] = static_cast<uint8_t>(v & 0xFF);
}

static uint16_t calc_ipv4_csum(const uint8_t *hdr, uint32_t len) {
    uint32_t sum = 0;
    for (uint32_t i = 0; i + 1 < len; i += 2) {
        sum += (static_cast<uint32_t>(hdr[i]) << 8) | hdr[i + 1];
    }
    while (sum >> 16) {
        sum = (sum & 0xFFFFu) + (sum >> 16);
    }
    return static_cast<uint16_t>(~sum & 0xFFFFu);
}

void init_bpf_maps(VmState *vm) {
    xdp_arenas_reset();

    // Populate BPF_MAP_TYPE_PROG_ARRAY in isolated Memory 2 ($map_mem)
    for (uint32_t slot = 0; slot < vm->num_progs; ++slot) {
        xdp_map_store32(MAP_PROG_ARRAY_BASE + slot * 4u, slot);
    }

    // Populate BPF_MAP_TYPE_LPM_TRIE CIDR blocklist (40 realistic threat prefixes)
    LpmRule rules[40];
    uint64_t seed = 0xeb9fcafe12345678ULL;
    const uint32_t fixed_nets[8] = {
        0xC0A86300u, // 192.168.99.0/24
        0xCB007100u, // 203.0.113.0/24
        0xC6336400u, // 198.51.100.0/24
        0xB9DC6400u, // 185.220.100.0/22
        0x2D9B0000u, // 45.155.0.0/16
        0x5B000000u, // 91.0.0.0/16
        0x0A630000u, // 10.99.0.0/16
        0xAC10F000u, // 172.16.240.0/20
    };
    const uint32_t fixed_lens[8] = { 24, 24, 24, 22, 16, 16, 16, 20 };

    for (uint32_t i = 0; i < 40; ++i) {
        uint32_t plen = (i < 8) ? fixed_lens[i] : static_cast<uint32_t>(16 + (glorp_splitmix64(&seed) % 13));
        uint32_t mask = (plen == 0) ? 0u : (0xFFFFFFFFu << (32u - plen));
        uint32_t net = (i < 8)
            ? (fixed_nets[i] & mask)
            : (static_cast<uint32_t>(glorp_splitmix64(&seed)) & mask);
        rules[i] = LpmRule{ net, mask, plen, 1u };
    }
    xdp_map_copy_in(MAP_LPM_BASE, rules, sizeof(rules));
    vm->lpm_rule_count = 40;
}

static const char *kHttpPayloads[8] = {
    "GET /index.html HTTP/1.1\r\nHost: edge.wasm.fyi\r\nUser-Agent: curl/8.9\r\nAccept: */*\r\n\r\n",
    "POST /api/v1/submit HTTP/1.1\r\nHost: api.wasm.fyi\r\nContent-Type: application/json\r\nContent-Length: 14\r\n\r\n{\"ok\":true}",
    "GET /api/metrics?fmt=prom HTTP/1.1\r\nHost: mon.wasm.fyi\r\nAuthorization: Bearer tok\r\n\r\n",
    "GET /static/../../etc/passwd HTTP/1.1\r\nHost: edge.wasm.fyi\r\nUser-Agent: nikto\r\n\r\n",
    "GET /search?q=1+UNION+SELECT+pass HTTP/1.1\r\nHost: edge.wasm.fyi\r\nUser-Agent: sqlmap\r\n\r\n",
    "GET /comment?msg=<SCRIPT>alert(1)</SCRIPT> HTTP/1.1\r\nHost: edge.wasm.fyi\r\n\r\n",
    "BAD_METHOD_NO_CRLF_GARBAGE_PAYLOAD\x00\x01\x02",
    "GET /api/metrics/xdp HTTP/1.1\r\nHost: mon.wasm.fyi\r\nAccept: text/plain\r\n\r\n",
};

// Synthesize 2,400 realistic Ethernet/VLAN/IPv4/IPv6/TCP/UDP/ICMP/HTTP packets into isolated
// pkt_mem (Memory 1) and run every packet through the verified multi-stage tail-call eBPF VM.
uint64_t run_packet_workload(VmState *vm) {
    uint64_t rng = 0x7d90eb9f0001beefULL;
    uint8_t frame[384];
    uint64_t verdict_hash = glorp_fnv1a64_init();

    constexpr uint32_t NUM_PACKETS = 2400;
    constexpr uint32_t RING_SLOTS = 256;
    constexpr uint32_t SLOT_STRIDE = 512;

    for (uint32_t pkt_i = 0; pkt_i < NUM_PACKETS; ++pkt_i) {
        const uint64_t r = glorp_splitmix64(&rng);
        const uint32_t kind = static_cast<uint32_t>(r % 100);
        const bool use_vlan = ((r >> 8) & 3u) == 0;
        memset(frame, 0, sizeof(frame));

        // Ethernet MACs
        for (int b = 0; b < 12; ++b) frame[b] = static_cast<uint8_t>((r >> (b * 3)) ^ (pkt_i + b));
        uint32_t off = 12;
        if (use_vlan) {
            put_be16(frame + off, 0x8100);
            put_be16(frame + off + 2, static_cast<uint16_t>(100 + (pkt_i & 0x1F)));
            off += 4;
        }

        uint32_t pkt_len = 0;

        if (kind < 3) {
            // Runt / truncated Ethernet frame
            pkt_len = 10;
        } else if (kind < 18) {
            // IPv6 packet (TCP or ICMPv6)
            put_be16(frame + off, 0x86DD);
            off += 2;
            const uint32_t l3 = off;
            frame[l3 + 0] = 0x60; // version 6
            const uint8_t nh = (kind < 12) ? 6 : 58; // TCP or ICMPv6
            put_be16(frame + l3 + 4, 24); // payload length
            frame[l3 + 6] = nh;
            frame[l3 + 7] = (kind == 17) ? 1 : 64; // hop limit (1 triggers drop)
            put_be32(frame + l3 + 8, 0x20010DB8u);
            put_be32(frame + l3 + 12, static_cast<uint32_t>(r));
            put_be32(frame + l3 + 24, 0x26064700u);
            put_be32(frame + l3 + 28, static_cast<uint32_t>(r >> 32));
            pkt_len = l3 + 40 + 24;
        } else {
            // IPv4 packet
            put_be16(frame + off, 0x0800);
            off += 2;
            const uint32_t l3 = off;

            uint32_t src_ip = 0x0A010000u | static_cast<uint32_t>((r >> 16) & 0x03FFu);
            uint32_t dst_ip = 0xAC100001u | static_cast<uint32_t>((r >> 28) & 0x00FFu);
            uint8_t proto = 6; // TCP
            uint16_t src_port = static_cast<uint16_t>(1024 + ((r >> 20) % 40000));
            uint16_t dst_port = 443;
            uint8_t tcp_flags = 0x18; // PSH+ACK
            const char *http_payload = nullptr;
            bool corrupt_csum = false;

            if (kind < 28) {
                // Blocked source CIDR (matches LPM blocklist)
                const uint32_t bad_bases[4] = { 0xC0A86300u, 0xCB007100u, 0x2D9B1200u, 0xB9DC6500u };
                src_ip = bad_bases[(r >> 12) & 3u] | static_cast<uint32_t>(r & 0xFFu);
            } else if (kind < 40) {
                // SYN-flood burst from concentrated attacker flows (hits rate limiter > 6 SYNs)
                src_ip = 0xC6120000u | static_cast<uint32_t>((r >> 10) & 0x0Fu);
                src_port = static_cast<uint16_t>(40000 + ((r >> 14) & 0x03u));
                dst_port = 443;
                tcp_flags = 0x02; // SYN only
            } else if (kind < 50) {
                // UDP traffic (half amplification ports 11211/1900, half legitimate QUIC/DNS)
                proto = 17;
                dst_port = ((r >> 12) & 1u) ? 11211 : 443;
            } else if (kind < 56) {
                // ICMP echo request (bounced as XDP_TX)
                proto = 1;
            } else if (kind < 59) {
                // Bad IPv4 header checksum
                corrupt_csum = true;
            } else {
                // HTTP/1.1 traffic routed all the way through L2 -> L3 -> L4 -> L7 WAF!
                proto = 6;
                dst_port = ((r >> 11) & 1u) ? 80 : 8080;
                http_payload = kHttpPayloads[(r >> 16) & 7u];
            }

            const uint32_t l4_off = l3 + 20;
            uint32_t pay_len = 0;
            uint32_t l4_len = 20;

            if (proto == 6) {
                l4_len = 20;
                put_be16(frame + l4_off + 0, src_port);
                put_be16(frame + l4_off + 2, dst_port);
                put_be32(frame + l4_off + 4, pkt_i * 1460u);
                frame[l4_off + 12] = 0x50; // data offset = 5 (20 bytes)
                frame[l4_off + 13] = tcp_flags;
                put_be16(frame + l4_off + 14, 65535);
                if (http_payload != nullptr) {
                    pay_len = static_cast<uint32_t>(strlen(http_payload));
                    memcpy(frame + l4_off + 20, http_payload, pay_len);
                } else {
                    pay_len = 16;
                    put_be32(frame + l4_off + 20, static_cast<uint32_t>(r));
                }
            } else if (proto == 17) {
                l4_len = 8;
                pay_len = 24;
                put_be16(frame + l4_off + 0, src_port);
                put_be16(frame + l4_off + 2, dst_port);
                put_be16(frame + l4_off + 4, static_cast<uint16_t>(l4_len + pay_len));
            } else {
                l4_len = 8;
                pay_len = 16;
                frame[l4_off + 0] = 8; // ICMP Echo Request
            }

            const uint16_t ip_total_len = static_cast<uint16_t>(20 + l4_len + pay_len);
            frame[l3 + 0] = 0x45; // IPv4, IHL=5
            put_be16(frame + l3 + 2, ip_total_len);
            put_be16(frame + l3 + 4, static_cast<uint16_t>(pkt_i));
            frame[l3 + 8] = 64; // TTL
            frame[l3 + 9] = proto;
            put_be32(frame + l3 + 12, src_ip);
            put_be32(frame + l3 + 16, dst_ip);
            uint16_t csum = calc_ipv4_csum(frame + l3, 20);
            if (corrupt_csum) csum ^= 0x00FFu;
            put_be16(frame + l3 + 10, csum);
            pkt_len = l3 + ip_total_len;
        }

        // Write frame into isolated pkt_mem ring slot (Memory 1)
        const uint32_t ring_off = (pkt_i % RING_SLOTS) * SLOT_STRIDE;
        xdp_pkt_copy_in(ring_off, frame, pkt_len);

        // Execute multi-stage verified eBPF XDP program chain starting at Prog 0
        vm->ctx = XdpContext{ ring_off, pkt_len, 0, 0, 0, pkt_i, 0 };
        const uint32_t action = run_xdp_program(vm, 0);

        // Record XDP action counter in isolated map_mem (Memory 2)
        if (action <= XDP_REDIRECT) {
            const uint32_t coff = MAP_COUNTERS_BASE + action * 8u;
            xdp_map_store64(coff, xdp_map_load64(coff) + 1u);
        }

        verdict_hash = glorp_fnv1a64_u64(
            verdict_hash,
            (static_cast<uint64_t>(action) << 56) ^
            (static_cast<uint64_t>(vm->tail_call_depth) << 48) ^
            (static_cast<uint64_t>(vm->insns_executed) << 32) ^
            vm->ctx.meta_hash);
    }

    return verdict_hash;
}

} // namespace xdp
