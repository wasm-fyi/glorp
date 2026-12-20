module fib_workload;
import types;
import radix_trie;

nothrow @nogc:

private ulong fnv1a_u64(ulong h, ulong v) {
    return (h ^ v) * 0x100000001b3UL;
}

private uint splitmix32(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return cast(uint)(z ^ (z >> 31));
}

private uint ipv4(ubyte a, ubyte b, ubyte c, ubyte d) {
    return (cast(uint)a << 24) | (cast(uint)b << 16) | (cast(uint)c << 8) | cast(uint)d;
}

struct SeedRoute {
    uint  prefix;
    ubyte len;
    uint  nh;
}

ulong run_lpm_workload(FibTable* fib) {
    fib_reset(fib);

    // Register 64 next-hops across 8 egress interfaces and multiple ASNs
    for (uint i = 0; i < 64; i++) {
        NextHopInfo nh;
        nh.gateway = ipv4(172, 16, cast(ubyte)(i >> 3), cast(ubyte)(1 + (i & 7)));
        nh.if_index = cast(ushort)(i % 8);
        nh.metric = cast(ushort)(10 + (i * 5) % 200);
        nh.asn = 64512u + i * 17u;
        nh.ecmp_group = i & 3u;
        nh.flags = 1;
        nh.weight = cast(ubyte)(1 + (i & 7));
        fib_add_nexthop(fib, nh);
    }

    ulong rng = 0x243f6a8885a308d3UL;
    SeedRoute[2600] seeded;
    uint n_seeded = 0;

    // 1. Default route 0.0.0.0/0
    trie_insert(fib, 0u, 0, 0);
    seeded[n_seeded++] = SeedRoute(0u, 0, 0);

    // 2. Regional /8 aggregates
    immutable ubyte[6] r8 = [10, 44, 100, 172, 192, 198];
    for (size_t i = 0; i < 6; i++) {
        uint p = ipv4(r8[i], 0, 0, 0);
        uint nh = cast(uint)(1 + (i % 63));
        trie_insert(fib, p, 8, nh);
        seeded[n_seeded++] = SeedRoute(p, 8, nh);
    }

    // 3. 2500 synthetic DFZ-like prefixes (/12 .. /32) with overlaps
    for (uint i = 0; i < 2500; i++) {
        uint r = splitmix32(&rng);
        ubyte top = r8[i % 6];
        ubyte b1 = cast(ubyte)((r >> 16) & 0xff);
        ubyte b2 = cast(ubyte)((r >> 8) & 0xff);
        ubyte b3 = cast(ubyte)(r & 0xff);
        uint ip = ipv4(top, b1, b2, b3);

        ubyte plen;
        uint bucket = i % 10;
        if (bucket < 2) plen = cast(ubyte)(12 + (i % 5));        // /12../16
        else if (bucket < 5) plen = cast(ubyte)(17 + (i % 6));   // /17../22
        else if (bucket < 8) plen = cast(ubyte)(23 + (i % 3));   // /23../25
        else if (bucket == 8) plen = cast(ubyte)(26 + (i % 5));  // /26../30
        else plen = 32;                                          // /32 host override

        uint masked = ip & prefix_mask(plen);
        uint nh = 1u + (r % 63u);
        if (!trie_insert(fib, masked, plen, nh)) return 0;
        seeded[n_seeded++] = SeedRoute(masked, plen, nh);
    }

    // 4. Cross-check 400 lookups against brute-force linear LPM oracle
    for (uint i = 0; i < 400; i++) {
        uint probe;
        if ((i & 3) == 0) {
            probe = splitmix32(&rng); // tests /0 fallback & /8 hits
        } else {
            uint base = seeded[(i * 7) % n_seeded].prefix;
            probe = base ^ (splitmix32(&rng) & 0x00000fffu);
        }
        int tr = trie_lookup(fib, probe);
        int lr = linear_lpm_oracle(fib, probe);
        if (tr != lr) {
            // Note: duplicate prefix inserts share the same route_idx in trie; check prefix_len & nh_idx equality
            if (tr < 0 || lr < 0) return 0;
            if (fib.routes[tr].prefix_len != fib.routes[lr].prefix_len ||
                fib.routes[tr].nh_idx != fib.routes[lr].nh_idx) {
                return 0;
            }
        }
    }

    // 5. BGP churn: withdraw 450 routes (exercising upward path re-compression) + inject 300 new routes
    for (uint i = 10; i < 460; i++) {
        trie_remove(fib, seeded[i].prefix, seeded[i].len);
    }
    for (uint i = 0; i < 300; i++) {
        uint r = splitmix32(&rng);
        ubyte plen = cast(ubyte)(16 + (r % 17)); // /16 .. /32
        uint p = ipv4(r8[(i + 2) % 6], cast(ubyte)(r >> 16), cast(ubyte)(r >> 8), cast(ubyte)r) & prefix_mask(plen);
        if (!trie_insert(fib, p, plen, 1u + (r % 63u))) return 0;
    }

    // Re-verify 300 lookups post-churn against linear oracle
    for (uint i = 0; i < 300; i++) {
        uint probe = ipv4(r8[i % 6], cast(ubyte)(i * 13), cast(ubyte)(i * 37), cast(ubyte)(i * 71));
        int tr = trie_lookup(fib, probe);
        int lr = linear_lpm_oracle(fib, probe);
        if (tr < 0 || lr < 0) return 0;
        if (fib.routes[tr].prefix_len != fib.routes[lr].prefix_len ||
            fib.routes[tr].nh_idx != fib.routes[lr].nh_idx) {
            return 0;
        }
    }

    // 6. High-throughput batch forwarding lookups (40,000 packets)
    ulong checksum = 0xcbf29ce484222325UL;
    uint[64] batch_ips;
    for (uint b = 0; b < 625; b++) {
        for (uint k = 0; k < 64; k++) {
            uint r = splitmix32(&rng);
            if ((k & 3) == 0) {
                batch_ips[k] = r;
            } else {
                uint base = seeded[(b * 19 + k * 7) % n_seeded].prefix;
                batch_ips[k] = base ^ (r & 0x000000ffu);
            }
        }
        for (uint k = 0; k < 64; k++) {
            int r_idx = trie_lookup(fib, batch_ips[k]);
            if (r_idx >= 0) {
                uint nh = fib.routes[r_idx].nh_idx;
                checksum = fnv1a_u64(checksum, (cast(ulong)fib.routes[r_idx].prefix_len << 32) | fib.nexthops[nh].gateway);
            }
        }
    }

    checksum = fnv1a_u64(checksum, fib.active_routes);
    checksum = fnv1a_u64(checksum, fib.active_nodes);
    checksum = fnv1a_u64(checksum, fib.insert_ops);
    checksum = fnv1a_u64(checksum, fib.remove_ops);
    checksum = fnv1a_u64(checksum, fib.lookup_ops);
    return checksum;
}
