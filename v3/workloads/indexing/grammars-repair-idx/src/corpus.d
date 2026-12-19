module corpus;

import types;

private void appendLiteral(ubyte* dst, ref size_t pos, size_t cap, const(char)* s, size_t slen) {
    for (size_t i = 0; i < slen && pos < cap; i++) {
        dst[pos++] = cast(ubyte)s[i];
    }
}

private void appendUInt(ubyte* dst, ref size_t pos, size_t cap, uint v) {
    char[12] tmp;
    int n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0) {
            tmp[n++] = cast(char)('0' + (v % 10));
            v /= 10;
        }
    }
    while (n > 0 && pos < cap) {
        dst[pos++] = cast(ubyte)tmp[--n];
    }
}

/// Generate a realistic repetitive telemetry/JSON + genomic-motif corpus of ~28 KiB
size_t generateCorpus(ubyte* outBuf, size_t maxLen, ulong seed) {
    static immutable char[14][6] svcNames = [
        "auth-gateway\0\0", "kv-shard-001\0\0", "query-router\0\0",
        "metrics-sink\0\0", "index-worker\0\0", "blob-compactor"
    ];
    static immutable size_t[6] svcLens = [12, 12, 12, 12, 12, 14];
    static immutable char[16] dnaBases = "ACGTACGTACGTGGCA";

    ulong st = seed;
    size_t pos = 0;
    uint rec = 0;

    while (pos + 160 < maxLen) {
        uint svcIdx = cast(uint)(splitmix64(&st) % 6);
        uint status = ((rec % 19) == 0) ? 503 : 200;
        uint lat = 12 + cast(uint)(splitmix64(&st) % 45);
        if (status != 200) lat += 300;

        appendLiteral(outBuf, pos, maxLen, "{\"svc\":\"", 8);
        appendLiteral(outBuf, pos, maxLen, svcNames[svcIdx].ptr, svcLens[svcIdx]);
        appendLiteral(outBuf, pos, maxLen, "\",\"status\":", 11);
        appendUInt(outBuf, pos, maxLen, status);
        appendLiteral(outBuf, pos, maxLen, ",\"lat_us\":", 10);
        appendUInt(outBuf, pos, maxLen, lat);
        appendLiteral(outBuf, pos, maxLen, ",\"motif\":\"", 10);

        uint motifKind = cast(uint)(splitmix64(&st) & 3);
        for (uint k = 0; k < 24 && pos < maxLen; k++) {
            uint idx = (motifKind * 4 + k) & 15;
            ubyte ch = cast(ubyte)dnaBases[idx];
            if ((rec & 7) == 7 && k == 11) {
                ch = cast(ubyte)'T';
            }
            outBuf[pos++] = ch;
        }
        appendLiteral(outBuf, pos, maxLen, "\"}\n", 3);
        rec++;
    }
    return pos;
}
