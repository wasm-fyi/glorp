module main;

import ja4;

@nogc nothrow:

__gshared ubyte[512] gPkt;

pragma(inline, true)
ulong splitmix64(ulong* state) {
    *state += 0x9E3779B97F4A7C15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

void writeU16BE(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v >> 8);
    p[1] = cast(ubyte)v;
}

uint appendExt(ubyte* buf, uint pos, ushort extType, const(ubyte)* payload, uint len) {
    writeU16BE(buf + pos, extType);
    writeU16BE(buf + pos + 2u, cast(ushort)len);
    pos += 4u;
    foreach (i; 0 .. len) buf[pos + i] = payload[i];
    return pos + len;
}

uint buildClientHello(ubyte* pkt, uint profile, ulong* rng) {
    // TLS Record Header
    pkt[0] = 0x16; // Handshake
    pkt[1] = 0x03;
    pkt[2] = 0x01; // TLS 1.0 record legacy
    // pkt[3..5] filled later

    // Handshake Header
    pkt[5] = 0x01; // ClientHello
    // pkt[6..9] 24-bit length filled later

    uint pos = 9u;
    // client_version = TLS 1.2 (0x0303)
    writeU16BE(pkt + pos, 0x0303u);
    pos += 2u;

    // 32 bytes random
    foreach (k; 0 .. 4) {
        ulong r = splitmix64(rng);
        foreach (b; 0 .. 8) {
            pkt[pos++] = cast(ubyte)(r >> (b * 8));
        }
    }

    // Session ID (32 bytes for modern browser, 0 for bot)
    if (profile <= 2u) {
        pkt[pos++] = 32u;
        foreach (k; 0 .. 32) pkt[pos++] = cast(ubyte)(0xA0u + k);
    } else {
        pkt[pos++] = 0u;
    }

    // Cipher suites
    static immutable ushort[16] CHROME_CS = [
        0x4a4a, 0x1301, 0x1302, 0x1303, 0xc02b, 0xc02f, 0xc02c, 0xc030,
        0xcca9, 0xcca8, 0xc013, 0xc014, 0x009c, 0x009d, 0x002f, 0x0035
    ];
    static immutable ushort[12] FIREFOX_CS = [
        0x1301, 0x1303, 0x1302, 0xc02b, 0xc02f, 0xcca9, 0xcca8, 0xc02c,
        0xc030, 0xc00a, 0xc009, 0xc013
    ];
    static immutable ushort[4] BOT_CS = [0x1301, 0xc02f, 0x002f, 0x0035];
    static immutable ushort[2] FLOOD_CS = [0x002f, 0x0035];

    const(ushort)* csPtr = CHROME_CS.ptr;
    uint csCount = 16;
    if (profile == 1u) { csPtr = FIREFOX_CS.ptr; csCount = 12; }
    else if (profile == 2u) { csPtr = CHROME_CS.ptr; csCount = 15; }
    else if (profile == 3u) { csPtr = BOT_CS.ptr; csCount = 4; }
    else if (profile >= 4u) { csPtr = FLOOD_CS.ptr; csCount = 2; }

    writeU16BE(pkt + pos, cast(ushort)(csCount * 2u));
    pos += 2u;
    foreach (i; 0 .. csCount) {
        writeU16BE(pkt + pos, csPtr[i]);
        pos += 2u;
    }

    // Compression methods: 1 method (null)
    pkt[pos++] = 1u;
    pkt[pos++] = 0u;

    // Extensions
    uint extLenPos = pos;
    pos += 2u;
    uint extStart = pos;

    if (profile <= 3u) {
        // GREASE extension for Chrome/Safari
        if (profile == 0u || profile == 2u) {
            ubyte[0] empty;
            pos = appendExt(pkt, pos, 0x7a7au, empty.ptr, 0u);
        }
        // SNI (0x0000) for browsers and polite bots, omitted for flood scanner (profile 4/5)
        static immutable ubyte[16] SNI_HOST = [
            0x00, 0x0e, 0x00, 0x00, 0x0b,
            'e', 'd', 'g', 'e', '.', 't', 'l', 's', '.', 'i', 'o'
        ];
        pos = appendExt(pkt, pos, 0x0000u, SNI_HOST.ptr, 16u);
    }

    if (profile <= 2u) {
        // ALPN h2 (0x0010)
        static immutable ubyte[5] ALPN_H2 = [0x00, 0x03, 0x02, 'h', '2'];
        pos = appendExt(pkt, pos, 0x0010u, ALPN_H2.ptr, 5u);

        // supported_groups (0x000a)
        static immutable ubyte[8] GROUPS = [0x00, 0x06, 0x00, 0x1d, 0x00, 0x17, 0x00, 0x18];
        pos = appendExt(pkt, pos, 0x000au, GROUPS.ptr, 8u);

        // signature_algorithms (0x000d)
        static immutable ubyte[10] SIGALGS = [0x00, 0x08, 0x04, 0x03, 0x08, 0x04, 0x04, 0x01, 0x05, 0x03];
        pos = appendExt(pkt, pos, 0x000du, SIGALGS.ptr, 10u);

        // supported_versions (0x002b) -> TLS 1.3 + TLS 1.2 (+ GREASE for Chrome)
        static immutable ubyte[7] SV_CHROME = [0x06, 0x9a, 0x9a, 0x03, 0x04, 0x03, 0x03];
        static immutable ubyte[5] SV_FF     = [0x04, 0x03, 0x04, 0x03, 0x03];
        if (profile == 0u || profile == 2u) {
            pos = appendExt(pkt, pos, 0x002bu, SV_CHROME.ptr, 7u);
        } else {
            pos = appendExt(pkt, pos, 0x002bu, SV_FF.ptr, 5u);
        }

        // key_share (0x0033) + ec_point_formats (0x000b) + padding (0x0015)
        static immutable ubyte[4] PF = [0x01, 0x00, 0x00, 0x00];
        pos = appendExt(pkt, pos, 0x000bu, PF.ptr, 2u);
        pos = appendExt(pkt, pos, 0x0033u, PF.ptr, 4u);
    } else if (profile == 3u) {
        // Headless bot: TLS 1.3 but no GREASE, http/1.1 ALPN, minimal extensions
        static immutable ubyte[11] ALPN_H1 = [0x00, 0x09, 0x08, 'h', 't', 't', 'p', '/', '1', '.', '1'];
        pos = appendExt(pkt, pos, 0x0010u, ALPN_H1.ptr, 11u);
        static immutable ubyte[3] SV_BOT = [0x02, 0x03, 0x04];
        pos = appendExt(pkt, pos, 0x002bu, SV_BOT.ptr, 3u);
    } else if (profile == 4u) {
        // DDoS flood scanner: TLS 1.2, no SNI, no ALPN, no sig_algs
        static immutable ubyte[2] EXT_MIN = [0x00, 0x00];
        pos = appendExt(pkt, pos, 0x0017u, EXT_MIN.ptr, 0u);
    }

    uint extTotal = pos - extStart;
    writeU16BE(pkt + extLenPos, cast(ushort)extTotal);

    uint hsLen = pos - 9u;
    pkt[6] = cast(ubyte)(hsLen >> 16);
    pkt[7] = cast(ubyte)(hsLen >> 8);
    pkt[8] = cast(ubyte)hsLen;

    uint recLen = pos - 5u;
    writeU16BE(pkt + 3u, cast(ushort)recLen);

    // Profile 5: truncated SYN/ClientHello flood packet
    if (profile == 5u && pos > 60u) {
        return pos - 18u;
    }
    return pos;
}

extern (C) ulong benchmark() {
    ulong rng = 0x4A41345F544C5332UL;
    ulong h = 14695981039346656037UL;
    uint[4] actionCounts;
    actionCounts[] = 0;

    foreach (i; 0 .. 600u) {
        uint profile = i % 6u;
        char proto = (profile == 2u) ? 'q' : 't';
        uint pktLen = buildClientHello(gPkt.ptr, profile, &rng);
        Ja4Result r = computeJa4(gPkt.ptr, pktLen, proto);

        if (r.ja4[10] != '_' || r.ja4[23] != '_') {
            return 0xDEAD0001UL;
        }
        actionCounts[r.action]++;
        foreach (k; 0 .. 36u) {
            h = fnv1a64(h, cast(ulong)r.ja4[k]);
        }
        h = fnv1a64(h, (cast(ulong)r.botScore << 16) | (cast(ulong)r.greaseCount << 8) | cast(ulong)r.action);
    }

    foreach (a; 0 .. 4u) {
        h = fnv1a64(h, cast(ulong)actionCounts[a]);
    }
    return h;
}
