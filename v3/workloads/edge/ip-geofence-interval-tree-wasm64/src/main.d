module main;

import ip_parse;
import geofence;

extern (C) void* memset(void* dst, int c, size_t n) @nogc nothrow {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

extern (C) void* memcpy(void* dst, const(void)* src, size_t n) @nogc nothrow {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private __gshared GeoTable gTable;

private ulong splitmix64(ref ulong state) @nogc nothrow pure {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private ulong fnv1aU64(ulong h, ulong v) @nogc nothrow pure {
    return (h ^ v) * 1099511628211UL;
}

private void populateTable() @nogc nothrow {
    gTable.v4RuleCount = 0;
    gTable.v6RuleCount = 0;

    // Seed well-known & nested CIDRs for KAT + realistic edge geo-routing
    addV4Cidr(gTable, "198.51.100.0/24", GeoMeta(packCountry('U', 'S'), FLAG_NONE, 64500));
    addV4Cidr(gTable, "198.51.100.128/26", GeoMeta(packCountry('D', 'E'), FLAG_VPN, 64501));
    addV4Cidr(gTable, "198.51.100.192/28", GeoMeta(packCountry('N', 'L'), FLAG_TOR | FLAG_PROXY, 64502));
    addV4Cidr(gTable, "203.0.113.0/24", GeoMeta(packCountry('J', 'P'), FLAG_MOBILE, 2516));
    addV4Cidr(gTable, "192.0.2.0/24", GeoMeta(packCountry('G', 'B'), FLAG_DATACENTER, 13335));
    addV4Cidr(gTable, "8.8.8.0/24", GeoMeta(packCountry('U', 'S'), FLAG_DATACENTER, 15169));
    addV4Cidr(gTable, "1.1.1.0/24", GeoMeta(packCountry('A', 'U'), FLAG_DATACENTER, 13335));

    // Add 320 procedural non-overlapping and nested IPv4 CIDR allocations
    static immutable char[16] ccA = ['U','C','D','G','F','J','S','K','A','B','I','E','N','P','M','T'];
    static immutable char[16] ccB = ['S','A','E','B','R','P','G','R','U','R','N','S','L','L','X','W'];

    ulong rng = 0x243f6a8885a308d3UL;
    for (uint i = 0; i < 320; i++) {
        ulong r = splitmix64(rng);
        uint o1 = 11 + (i / 2);
        if (o1 == 127) o1 = 128;
        if (o1 == 172) o1 = 173;
        if (o1 == 192) o1 = 193;
        uint o2 = cast(uint)((i & 1) * 128 + ((r >> 8) & 0x70));
        ubyte pfx = (i % 7 == 0) ? 16 : ((i % 3 == 0) ? 20 : 22);
        uint ip = (o1 << 24) | (o2 << 16);
        uint mask = ~0u << (32 - pfx);
        uint start = ip & mask;
        uint end = start | ~mask;

        size_t ci = cast(size_t)(r % 16);
        ushort flags = cast(ushort)((r >> 16) & 0x1F);
        uint asn = 1000 + cast(uint)((r >> 24) % 60000);
        addV4Range(gTable, start, end, pfx, GeoMeta(packCountry(ccA[ci], ccB[ci]), flags, asn));

        // Nested /26 VPN/Tor exit sub-block inside every 8th allocation
        if ((i & 7) == 0) {
            uint subStart = start + 64;
            uint subEnd = subStart + 63;
            addV4Range(gTable, subStart, subEnd, 26,
                       GeoMeta(packCountry(ccA[(ci + 3) & 15], ccB[(ci + 3) & 15]),
                               cast(ushort)(FLAG_VPN | FLAG_TOR), asn + 77));
        }
    }

    // Seed IPv6 CIDRs including nested /48s inside /32s
    addV6Cidr(gTable, "2001:db8::/32", GeoMeta(packCountry('U', 'S'), FLAG_NONE, 64510));
    addV6Cidr(gTable, "2001:db8:cafe::/48", GeoMeta(packCountry('C', 'H'), FLAG_TOR, 64511));
    addV6Cidr(gTable, "2400:cb00::/32", GeoMeta(packCountry('U', 'S'), FLAG_DATACENTER, 13335));
    addV6Cidr(gTable, "2a00:1450::/32", GeoMeta(packCountry('I', 'E'), FLAG_DATACENTER, 15169));
    addV6Cidr(gTable, "2606:4700::/32", GeoMeta(packCountry('U', 'S'), FLAG_DATACENTER, 13335));

    for (uint i = 0; i < 140; i++) {
        ulong r = splitmix64(rng);
        ulong hi = (0x2001UL << 48) | (cast(ulong)(0x0dc0 + i) << 32) | ((r & 0xFFFFUL) << 16);
        ubyte pfx = (i % 5 == 0) ? 32 : 48;
        ulong maskHi = pfx == 32 ? 0xFFFFFFFF00000000UL : 0xFFFFFFFFFFFF0000UL;
        IpV6 s = IpV6(hi & maskHi, 0UL);
        IpV6 e = IpV6(s.hi | ~maskHi, ~0UL);
        size_t ci = cast(size_t)(r % 16);
        ushort flags = cast(ushort)((r >> 12) & 0x1F);
        uint asn = 20000 + cast(uint)((r >> 20) % 45000);
        addV6Range(gTable, s, e, pfx, GeoMeta(packCountry(ccA[ci], ccB[ci]), flags, asn));
    }

    buildV4Index(gTable);
    buildV6Index(gTable);
}

private uint runKats() @nogc nothrow {
    GeoMeta m;
    uint ip4;

    if (!parseIpv4("198.51.100.10", ip4)) return 1;
    if (!lookupV4(gTable, ip4, m) || m.countryCode != packCountry('U', 'S') || m.asn != 64500) return 2;

    if (!parseIpv4("198.51.100.150", ip4)) return 3;
    if (!lookupV4(gTable, ip4, m) || m.countryCode != packCountry('D', 'E') || m.flags != FLAG_VPN) return 4;

    if (!parseIpv4("198.51.100.200", ip4)) return 5;
    if (!lookupV4(gTable, ip4, m) || m.countryCode != packCountry('N', 'L') || m.asn != 64502) return 6;

    if (!parseIpv4("198.51.100.220", ip4)) return 12;
    if (!lookupV4(gTable, ip4, m) || m.countryCode != packCountry('U', 'S') || m.asn != 64500) return 13;

    IpV6 ip6;
    if (!parseIpv6("2001:db8:cafe::1", ip6)) return 7;
    if (!lookupV6(gTable, ip6, m) || m.countryCode != packCountry('C', 'H') || m.flags != FLAG_TOR) return 8;

    if (!parseIpv6("::ffff:203.0.113.42", ip6)) return 9;
    if (!lookupV6(gTable, ip6, m) || m.countryCode != packCountry('J', 'P') || m.asn != 2516) return 10;

    for (size_t i = 1; i < gTable.v4Count; i++) {
        if (gTable.v4Table[i - 1].end >= gTable.v4Table[i].start) return 11;
    }
    return 0;
}

extern (C) ulong benchmark() @nogc nothrow {
    populateTable();
    uint katErr = runKats();
    if (katErr != 0) {
        return 0xDEAD0000UL + katErr;
    }

    ulong rng = 0x13579bdf2468ace0UL;
    ulong hash = 14695981039346656037UL;

    // Query 1200 IPv4 and 800 IPv6 addresses
    for (uint i = 0; i < 1200; i++) {
        ulong r = splitmix64(rng);
        uint ip4;
        if (i % 5 == 0) {
            ip4 = 0xC6336400u | cast(uint)(r & 0xFF); // 198.51.100.x
        } else {
            uint o1 = 11 + cast(uint)((r >> 24) % 160);
            ip4 = (o1 << 24) | cast(uint)(r & 0x00FFFFFFu);
        }
        GeoMeta m;
        bool hit = lookupV4(gTable, ip4, m);
        hash = fnv1aU64(hash, hit ? 1UL : 0UL);
        hash = fnv1aU64(hash, m.countryCode);
        hash = fnv1aU64(hash, m.flags);
        hash = fnv1aU64(hash, m.asn);
    }

    for (uint i = 0; i < 800; i++) {
        ulong r = splitmix64(rng);
        IpV6 ip6;
        if (i % 4 == 0) {
            ip6 = IpV6(0x20010db800000000UL | ((r & 0x3UL) == 0 ? 0x0000cafe00000000UL : (r & 0xFFFFFFFFUL)), r);
        } else {
            uint idx = cast(uint)((r >> 16) % 150);
            ulong hi = (0x2001UL << 48) | (cast(ulong)(0x0dc0 + idx) << 32) | (r & 0xFFFFFFFFUL);
            ip6 = IpV6(hi, r ^ 0x5555555555555555UL);
        }
        GeoMeta m;
        bool hit = lookupV6(gTable, ip6, m);
        hash = fnv1aU64(hash, hit ? 1UL : 0UL);
        hash = fnv1aU64(hash, m.countryCode);
        hash = fnv1aU64(hash, m.flags);
        hash = fnv1aU64(hash, m.asn);
    }

    return hash;
}
