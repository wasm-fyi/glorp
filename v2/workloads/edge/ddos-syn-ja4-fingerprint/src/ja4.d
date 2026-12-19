module ja4;

import core.simd;
import sha256;

@nogc nothrow:

enum uint MAX_CIPHERS = 64;
enum uint MAX_EXTS    = 64;
enum uint MAX_SIGALGS = 32;

enum ubyte ACTION_ALLOW     = 0;
enum ubyte ACTION_CHALLENGE = 1;
enum ubyte ACTION_TARPIT    = 2;
enum ubyte ACTION_BLOCK     = 3;

struct Ja4Result {
    char[36] ja4;
    ubyte valid;
    ubyte hasSni;
    ubyte greaseCount;
    ubyte botScore;
    ubyte action;
    ushort tlsVersion;
    uint cipherCount;
    uint extCount;
}

pragma(inline, true)
ushort readU16BE(const(ubyte)* p) {
    return cast(ushort)((cast(ushort)p[0] << 8) | cast(ushort)p[1]);
}

pragma(inline, true)
bool isGrease(ushort v) {
    return (v & 0x0F0Fu) == 0x0A0Au && ((v >> 8) == (v & 0xFFu));
}

// SIMD128 scan counting GREASE 16-bit values across an 8-element aligned/padded vector
uint countGreaseSimd(const(ushort)* vals, uint count) {
    uint grease = 0;
    uint i = 0;
    ushort8 maskLo = [0x0F0Fu, 0x0F0Fu, 0x0F0Fu, 0x0F0Fu, 0x0F0Fu, 0x0F0Fu, 0x0F0Fu, 0x0F0Fu];
    ushort8 pat    = [0x0A0Au, 0x0A0Au, 0x0A0Au, 0x0A0Au, 0x0A0Au, 0x0A0Au, 0x0A0Au, 0x0A0Au];
    while (i + 8u <= count) {
        ushort8 v = *cast(const(ushort8)*)(vals + i);
        ushort8 masked = v & maskLo;
        ushort8 hi = v >> 8;
        ushort8 lo = v & cast(ushort8)[0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu, 0xFFu];
        // Compare each lane safely
        foreach (k; 0 .. 8) {
            if (masked[k] == pat[k] && hi[k] == lo[k]) grease++;
        }
        i += 8u;
    }
    while (i < count) {
        if (isGrease(vals[i])) grease++;
        i++;
    }
    return grease;
}

void sortU16(ushort* arr, uint n) {
    foreach (i; 1 .. n) {
        ushort key = arr[i];
        int j = cast(int)i - 1;
        while (j >= 0 && arr[j] > key) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

uint formatU16HexList(const(ushort)* arr, uint n, ubyte* dst, uint cap) {
    static immutable char[16] HEX = "0123456789abcdef";
    uint pos = 0;
    foreach (i; 0 .. n) {
        if (i > 0u) {
            if (pos >= cap) break;
            dst[pos++] = ',';
        }
        if (pos + 4u > cap) break;
        ushort v = arr[i];
        dst[pos++] = cast(ubyte)HEX[(v >> 12) & 0xFu];
        dst[pos++] = cast(ubyte)HEX[(v >> 8) & 0xFu];
        dst[pos++] = cast(ubyte)HEX[(v >> 4) & 0xFu];
        dst[pos++] = cast(ubyte)HEX[v & 0xFu];
    }
    return pos;
}

pragma(inline, true)
bool isAsciiAlnum(ubyte c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

void extractAlpnChars(const(ubyte)* alpn, uint alpnLen, char* out2) {
    static immutable char[16] HEX = "0123456789abcdef";
    if (alpnLen == 0u) {
        out2[0] = '0';
        out2[1] = '0';
        return;
    }
    ubyte first = alpn[0];
    ubyte last  = alpn[alpnLen - 1u];
    if (isAsciiAlnum(first) && isAsciiAlnum(last)) {
        out2[0] = cast(char)first;
        out2[1] = cast(char)last;
    } else {
        out2[0] = HEX[first >> 4];
        out2[1] = HEX[last & 0x0Fu];
    }
}

void versionCodeStr(ushort ver, char* out2) {
    switch (ver) {
        case 0x0304: out2[0] = '1'; out2[1] = '3'; break;
        case 0x0303: out2[0] = '1'; out2[1] = '2'; break;
        case 0x0302: out2[0] = '1'; out2[1] = '1'; break;
        case 0x0301: out2[0] = '1'; out2[1] = '0'; break;
        default:     out2[0] = '0'; out2[1] = '0'; break;
    }
}

Ja4Result computeJa4(const(ubyte)* pkt, uint pktLen, char protoChar) {
    Ja4Result res;
    res.ja4[] = '0';
    res.ja4[10] = '_';
    res.ja4[23] = '_';
    res.valid = 0;
    res.hasSni = 0;
    res.greaseCount = 0;
    res.botScore = 0;
    res.action = ACTION_ALLOW;
    res.tlsVersion = 0;
    res.cipherCount = 0;
    res.extCount = 0;

    // TLS Record (5B) + Handshake (4B) + ClientVersion (2B) + Random (32B) + SidLen (1B) = 44B min
    if (pktLen < 44u || pkt[0] != 0x16u || pkt[5] != 0x01u) {
        res.botScore = 95;
        res.action = ACTION_BLOCK;
        return res;
    }

    uint pos = 9u;
    ushort clientVer = readU16BE(pkt + pos);
    pos += 2u + 32u; // skip client_version + 32-byte random

    if (pos >= pktLen) { res.botScore = 90; res.action = ACTION_BLOCK; return res; }
    uint sidLen = pkt[pos++];
    pos += sidLen;
    if (pos + 2u > pktLen) { res.botScore = 90; res.action = ACTION_BLOCK; return res; }

    uint csBytes = readU16BE(pkt + pos);
    pos += 2u;
    if (pos + csBytes > pktLen || (csBytes & 1u) != 0u) {
        res.botScore = 90;
        res.action = ACTION_BLOCK;
        return res;
    }

    ushort[MAX_CIPHERS] rawCiphers;
    ushort[MAX_CIPHERS] cleanCiphers;
    uint rawCsCount = csBytes >> 1;
    if (rawCsCount > MAX_CIPHERS) rawCsCount = MAX_CIPHERS;
    foreach (i; 0 .. rawCsCount) {
        rawCiphers[i] = readU16BE(pkt + pos + i * 2u);
    }
    pos += csBytes;

    uint grease = countGreaseSimd(rawCiphers.ptr, rawCsCount);
    uint cleanCsCount = 0;
    foreach (i; 0 .. rawCsCount) {
        if (!isGrease(rawCiphers[i])) {
            cleanCiphers[cleanCsCount++] = rawCiphers[i];
        }
    }

    if (pos >= pktLen) { res.botScore = 88; res.action = ACTION_BLOCK; return res; }
    uint compLen = pkt[pos++];
    pos += compLen;
    if (pos + 2u > pktLen) { res.botScore = 88; res.action = ACTION_BLOCK; return res; }

    uint extsBytes = readU16BE(pkt + pos);
    pos += 2u;
    if (pos + extsBytes > pktLen) {
        res.botScore = 92;
        res.action = ACTION_BLOCK;
        return res;
    }
    uint extsEnd = pos + extsBytes;

    ushort[MAX_EXTS] rawExts;
    ushort[MAX_EXTS] cleanExtsForHash;
    ushort[MAX_SIGALGS] sigAlgs;
    uint rawExtCount = 0;
    uint cleanExtTotal = 0;
    uint cleanExtHashCount = 0;
    uint sigAlgCount = 0;
    ushort bestVer = clientVer;
    bool hasSupportedGroups = false;
    bool hasSigAlgs = false;
    char[2] alpnChars = ['0', '0'];

    while (pos + 4u <= extsEnd) {
        ushort extType = readU16BE(pkt + pos);
        uint extLen = readU16BE(pkt + pos + 2u);
        pos += 4u;
        if (pos + extLen > extsEnd) {
            res.botScore = 92;
            res.action = ACTION_BLOCK;
            return res;
        }
        if (rawExtCount < MAX_EXTS) {
            rawExts[rawExtCount++] = extType;
        }

        if (!isGrease(extType)) {
            cleanExtTotal++;
            if (extType != 0x0000u && extType != 0x0010u && cleanExtHashCount < MAX_EXTS) {
                cleanExtsForHash[cleanExtHashCount++] = extType;
            }
        }

        // Parse key extensions
        if (extType == 0x0000u && extLen >= 5u) {
            // SNI extension: list_len(2), name_type(1), name_len(2)
            if (pkt[pos + 2u] == 0x00u) {
                res.hasSni = 1;
            }
        } else if (extType == 0x0010u && extLen >= 3u) {
            // ALPN: proto_list_len(2), first_proto_len(1), proto_bytes...
            uint firstLen = pkt[pos + 2u];
            if (firstLen > 0u && 3u + firstLen <= extLen) {
                extractAlpnChars(pkt + pos + 3u, firstLen, alpnChars.ptr);
            }
        } else if (extType == 0x002bu && extLen >= 3u) {
            // supported_versions: len(1), u16 versions...
            uint svBytes = pkt[pos];
            uint svCount = svBytes >> 1;
            uint maxSv = (extLen - 1u) >> 1;
            if (svCount > maxSv) svCount = maxSv;
            ushort highest = 0;
            foreach (k; 0 .. svCount) {
                ushort sv = readU16BE(pkt + pos + 1u + k * 2u);
                if (!isGrease(sv) && sv > highest) highest = sv;
            }
            if (highest != 0u) bestVer = highest;
        } else if (extType == 0x000au) {
            hasSupportedGroups = true;
        } else if (extType == 0x000du && extLen >= 2u) {
            hasSigAlgs = true;
            uint saBytes = readU16BE(pkt + pos);
            uint saCount = saBytes >> 1;
            uint maxSa = (extLen - 2u) >> 1;
            if (saCount > maxSa) saCount = maxSa;
            if (saCount > MAX_SIGALGS) saCount = MAX_SIGALGS;
            foreach (k; 0 .. saCount) {
                sigAlgs[k] = readU16BE(pkt + pos + 2u + k * 2u);
            }
            sigAlgCount = saCount;
        }

        pos += extLen;
    }

    grease += countGreaseSimd(rawExts.ptr, rawExtCount);
    res.greaseCount = cast(ubyte)(grease > 255u ? 255u : grease);
    res.tlsVersion = bestVer;
    res.cipherCount = cleanCsCount;
    res.extCount = cleanExtTotal;
    res.valid = 1;

    // Build JA4_a (10 chars): proto(1) + ver(2) + sni(1) + csCount(2) + extCount(2) + alpn(2)
    res.ja4[0] = protoChar;
    versionCodeStr(bestVer, &res.ja4[1]);
    res.ja4[3] = res.hasSni ? 'd' : 'i';
    uint cc = (cleanCsCount > 99u) ? 99u : cleanCsCount;
    uint ec = (cleanExtTotal > 99u) ? 99u : cleanExtTotal;
    res.ja4[4] = cast(char)('0' + (cc / 10u));
    res.ja4[5] = cast(char)('0' + (cc % 10u));
    res.ja4[6] = cast(char)('0' + (ec / 10u));
    res.ja4[7] = cast(char)('0' + (ec % 10u));
    res.ja4[8] = alpnChars[0];
    res.ja4[9] = alpnChars[1];
    res.ja4[10] = '_';

    // Build JA4_b: sorted non-GREASE ciphers -> SHA-256 12-char hex
    sortU16(cleanCiphers.ptr, cleanCsCount);
    ubyte[512] tmpBuf;
    uint bLen = formatU16HexList(cleanCiphers.ptr, cleanCsCount, tmpBuf.ptr, 512u);
    sha256Trunc12Hex(tmpBuf.ptr, bLen, &res.ja4[11]);
    res.ja4[23] = '_';

    // Build JA4_c: sorted non-GREASE exts (excl SNI/ALPN) [+ "_" + unsorted sigAlgs] -> SHA-256 12-char hex
    sortU16(cleanExtsForHash.ptr, cleanExtHashCount);
    uint cLen = formatU16HexList(cleanExtsForHash.ptr, cleanExtHashCount, tmpBuf.ptr, 512u);
    if (sigAlgCount > 0u && cLen + 1u < 512u) {
        tmpBuf[cLen++] = '_';
        cLen += formatU16HexList(sigAlgs.ptr, sigAlgCount, tmpBuf.ptr + cLen, 512u - cLen);
    }
    sha256Trunc12Hex(tmpBuf.ptr, cLen, &res.ja4[24]);

    // Bot/DDoS anomaly classifier
    uint score = 0;
    if (!res.hasSni) score += 25u;
    if (bestVer >= 0x0304u && grease == 0u) score += 20u;
    if (cleanCsCount <= 3u) score += 20u;
    if (cleanExtTotal <= 4u) score += 15u;
    if (alpnChars[0] == '0' && alpnChars[1] == '0') score += 10u;
    if (!hasSupportedGroups) score += 10u;
    if (!hasSigAlgs) score += 10u;
    if (score > 100u) score = 100u;

    res.botScore = cast(ubyte)score;
    if (score >= 70u) res.action = ACTION_BLOCK;
    else if (score >= 45u) res.action = ACTION_TARPIT;
    else if (score >= 25u) res.action = ACTION_CHALLENGE;
    else res.action = ACTION_ALLOW;

    return res;
}
