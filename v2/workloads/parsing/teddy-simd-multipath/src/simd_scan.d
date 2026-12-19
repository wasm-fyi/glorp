module simd_scan;

import core.simd;
import ldc.simd;
import ldc.intrinsics;

@nogc nothrow:

pragma(LDC_intrinsic, "llvm.wasm.swizzle")
private byte16 llvmWasmSwizzle(byte16 a, byte16 b);

pragma(LDC_intrinsic, "llvm.wasm.bitmask.v16i8")
private uint llvmWasmBitmask16(byte16 v);

enum uint MAX_PATTERNS = 64;
enum uint MAX_PAT_LEN = 32;
enum uint NUM_BUCKETS = 8;
enum uint MAX_BUCKET_PATS = 16;

struct PatternEntry {
    ubyte[MAX_PAT_LEN] bytes;
    ubyte len;
    ubyte id;
    ubyte bucket;
}

struct TeddyScanner {
    PatternEntry[MAX_PATTERNS] patterns;
    uint numPatterns;
    uint minLen;
    uint maskBytes; // 1, 2, or 3 fingerprint bytes

    // Low and high 4-bit nibble masks per fingerprint position [0..2]
    ubyte[16][3] loMask;
    ubyte[16][3] hiMask;

    // Bucket -> list of pattern indices in `patterns`
    ubyte[MAX_BUCKET_PATS][NUM_BUCKETS] bucketPats;
    ubyte[NUM_BUCKETS] bucketCounts;
}

struct MatchStats {
    uint totalMatches;
    uint simdCandidates;
    uint fpMismatches;
    ulong matchDigest;
}

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdUL;
    h ^= h >> 33;
    return h;
}

void initTeddy(TeddyScanner* t) {
    t.numPatterns = 0;
    t.minLen = 255;
    t.maskBytes = 1;
    for (uint j = 0; j < 3; j++) {
        for (uint k = 0; k < 16; k++) {
            t.loMask[j][k] = 0;
            t.hiMask[j][k] = 0;
        }
    }
    for (uint b = 0; b < NUM_BUCKETS; b++) {
        t.bucketCounts[b] = 0;
    }
}

bool addPattern(TeddyScanner* t, const(ubyte)* pat, uint len, ubyte id) {
    if (t.numPatterns >= MAX_PATTERNS || len == 0 || len > MAX_PAT_LEN) {
        return false;
    }
    uint idx = t.numPatterns;
    t.patterns[idx].len = cast(ubyte) len;
    t.patterns[idx].id = id;
    for (uint i = 0; i < len; i++) {
        t.patterns[idx].bytes[i] = pat[i];
    }
    if (len < t.minLen) {
        t.minLen = len;
    }
    t.numPatterns++;
    return true;
}

void compileTeddy(TeddyScanner* t) {
    if (t.numPatterns == 0) return;

    t.maskBytes = (t.minLen >= 3) ? 3 : ((t.minLen == 2) ? 2 : 1);

    for (uint j = 0; j < 3; j++) {
        for (uint k = 0; k < 16; k++) {
            t.loMask[j][k] = 0;
            t.hiMask[j][k] = 0;
        }
    }
    for (uint b = 0; b < NUM_BUCKETS; b++) {
        t.bucketCounts[b] = 0;
    }

    // Balance patterns across 8 buckets; fallback round-robin if a bucket fills
    for (uint i = 0; i < t.numPatterns; i++) {
        uint b = i & 7u;
        while (t.bucketCounts[b] >= MAX_BUCKET_PATS) {
            b = (b + 1u) & 7u;
        }
        t.patterns[i].bucket = cast(ubyte) b;
        ubyte cnt = t.bucketCounts[b];
        t.bucketPats[b][cnt] = cast(ubyte) i;
        t.bucketCounts[b] = cast(ubyte)(cnt + 1);

        ubyte bbit = cast(ubyte)(1u << b);
        for (uint j = 0; j < t.maskBytes; j++) {
            ubyte ch = t.patterns[i].bytes[j];
            t.loMask[j][ch & 0x0Fu] |= bbit;
            t.hiMask[j][(ch >> 4) & 0x0Fu] |= bbit;
        }
    }
}

private void verifyCandidateByte(
    const(TeddyScanner)* t,
    const(ubyte)* text,
    uint textLen,
    uint startPos,
    ubyte candMask,
    MatchStats* stats
) {
    uint mask = candMask;
    while (mask != 0) {
        uint b = cast(uint) llvm_cttz(mask, true);
        mask &= mask - 1u;
        uint cnt = t.bucketCounts[b];
        for (uint k = 0; k < cnt; k++) {
            uint pidx = t.bucketPats[b][k];
            const(PatternEntry)* p = &t.patterns[pidx];
            uint plen = p.len;
            if (startPos + plen > textLen) continue;
            bool eq = true;
            for (uint c = 0; c < plen; c++) {
                if (text[startPos + c] != p.bytes[c]) {
                    eq = false;
                    break;
                }
            }
            if (eq) {
                stats.totalMatches++;
                stats.matchDigest = mix64(stats.matchDigest, (cast(ulong) startPos << 16) | p.id);
            } else {
                stats.fpMismatches++;
            }
        }
    }
}

/**
 * Teddy SIMD128 multi-pattern scanner using i8x16.swizzle on low/high nibbles.
 * Processes 16 bytes per SIMD iteration with 1-byte, 2-byte, or 3-byte
 * fingerprint masks shifted across chunk boundaries.
 */
MatchStats scanTeddySimd(const(TeddyScanner)* t, const(ubyte)* text, uint textLen) {
    MatchStats stats;
    stats.totalMatches = 0;
    stats.simdCandidates = 0;
    stats.fpMismatches = 0;
    stats.matchDigest = 0xcbf29ce484222325UL;

    if (t.numPatterns == 0 || textLen < t.minLen) {
        return stats;
    }

    const ubyte16 nibbleMask = cast(ubyte16) 0x0F;
    const ubyte16 zeroVec = cast(ubyte16) 0;

    byte16 lo0 = cast(byte16) loadUnaligned!ubyte16(&t.loMask[0][0]);
    byte16 hi0 = cast(byte16) loadUnaligned!ubyte16(&t.hiMask[0][0]);
    byte16 lo1 = cast(byte16) loadUnaligned!ubyte16(&t.loMask[1][0]);
    byte16 hi1 = cast(byte16) loadUnaligned!ubyte16(&t.hiMask[1][0]);
    byte16 lo2 = cast(byte16) loadUnaligned!ubyte16(&t.loMask[2][0]);
    byte16 hi2 = cast(byte16) loadUnaligned!ubyte16(&t.hiMask[2][0]);

    uint pos = 0;

    if (t.maskBytes == 1) {
        while (pos + 16 <= textLen) {
            ubyte16 chunk = loadUnaligned!ubyte16(text + pos);
            byte16 lo = cast(byte16)(chunk & nibbleMask);
            byte16 hi = cast(byte16)((chunk >> 4) & nibbleMask);
            byte16 m0 = llvmWasmSwizzle(lo0, lo) & llvmWasmSwizzle(hi0, hi);
            byte16 nz = notEqualMask!ubyte16(cast(ubyte16) m0, zeroVec);
            uint hits = llvmWasmBitmask16(nz);
            if (hits != 0) {
                ubyte[16] lanes;
                storeUnaligned!ubyte16(cast(ubyte16) m0, &lanes[0]);
                while (hits != 0) {
                    uint lane = cast(uint) llvm_cttz(hits, true);
                    hits &= hits - 1u;
                    stats.simdCandidates++;
                    verifyCandidateByte(t, text, textLen, pos + lane, lanes[lane], &stats);
                }
            }
            pos += 16;
        }
        while (pos < textLen) {
            ubyte ch = text[pos];
            ubyte m = cast(ubyte)(t.loMask[0][ch & 0x0Fu] & t.hiMask[0][(ch >> 4) & 0x0Fu]);
            if (m != 0) {
                stats.simdCandidates++;
                verifyCandidateByte(t, text, textLen, pos, m, &stats);
            }
            pos++;
        }
    } else if (t.maskBytes == 2) {
        // 2-byte Teddy: load 16 bytes at pos and 16 bytes at pos+1 for zero-carry alignment,
        // or carry previous lane-15 mask across chunks via shufflevector.
        // We use single-load + lane shift with carry byte to stay strictly within textLen.
        ubyte prevM0 = 0;
        while (pos + 16 <= textLen) {
            ubyte16 chunk = loadUnaligned!ubyte16(text + pos);
            byte16 lo = cast(byte16)(chunk & nibbleMask);
            byte16 hi = cast(byte16)((chunk >> 4) & nibbleMask);

            ubyte16 m0 = cast(ubyte16)(llvmWasmSwizzle(lo0, lo) & llvmWasmSwizzle(hi0, hi));
            ubyte16 m1 = cast(ubyte16)(llvmWasmSwizzle(lo1, lo) & llvmWasmSwizzle(hi1, hi));

            // Shift m0 forward by 1 byte: lane 0 gets prevM0, lane k gets m0[k-1]
            ubyte16 carryVec = zeroVec;
            carryVec[0] = prevM0;
            ubyte16 shiftedM0 = shufflevector!(ubyte16,
                0, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30
            )(carryVec, m0);
            prevM0 = m0[15];

            ubyte16 cand = shiftedM0 & m1;
            byte16 nz = notEqualMask!ubyte16(cand, zeroVec);
            uint hits = llvmWasmBitmask16(nz);
            if (hits != 0) {
                ubyte[16] lanes;
                storeUnaligned!ubyte16(cand, &lanes[0]);
                while (hits != 0) {
                    uint lane = cast(uint) llvm_cttz(hits, true);
                    hits &= hits - 1u;
                    uint endPos = pos + lane;
                    if (endPos >= 1) {
                        stats.simdCandidates++;
                        verifyCandidateByte(t, text, textLen, endPos - 1, lanes[lane], &stats);
                    }
                }
            }
            pos += 16;
        }
        while (pos < textLen) {
            ubyte ch = text[pos];
            ubyte m0b = cast(ubyte)(t.loMask[0][ch & 0x0Fu] & t.hiMask[0][(ch >> 4) & 0x0Fu]);
            ubyte m1b = cast(ubyte)(t.loMask[1][ch & 0x0Fu] & t.hiMask[1][(ch >> 4) & 0x0Fu]);
            ubyte cand = cast(ubyte)(prevM0 & m1b);
            prevM0 = m0b;
            if (cand != 0 && pos >= 1) {
                stats.simdCandidates++;
                verifyCandidateByte(t, text, textLen, pos - 1, cand, &stats);
            }
            pos++;
        }
    } else {
        // 3-byte Teddy: shift m0 by +2 lanes and m1 by +1 lane across chunk boundaries
        ubyte prevM0_a = 0; // byte at pos - 2
        ubyte prevM0_b = 0; // byte at pos - 1
        ubyte prevM1_b = 0; // byte at pos - 1
        while (pos + 16 <= textLen) {
            ubyte16 chunk = loadUnaligned!ubyte16(text + pos);
            byte16 lo = cast(byte16)(chunk & nibbleMask);
            byte16 hi = cast(byte16)((chunk >> 4) & nibbleMask);

            ubyte16 m0 = cast(ubyte16)(llvmWasmSwizzle(lo0, lo) & llvmWasmSwizzle(hi0, hi));
            ubyte16 m1 = cast(ubyte16)(llvmWasmSwizzle(lo1, lo) & llvmWasmSwizzle(hi1, hi));
            ubyte16 m2 = cast(ubyte16)(llvmWasmSwizzle(lo2, lo) & llvmWasmSwizzle(hi2, hi));

            ubyte16 c0 = zeroVec;
            c0[0] = prevM0_a;
            c0[1] = prevM0_b;
            ubyte16 shiftedM0 = shufflevector!(ubyte16,
                0, 1, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29
            )(c0, m0);

            ubyte16 c1 = zeroVec;
            c1[0] = prevM1_b;
            ubyte16 shiftedM1 = shufflevector!(ubyte16,
                0, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30
            )(c1, m1);

            prevM0_a = m0[14];
            prevM0_b = m0[15];
            prevM1_b = m1[15];

            ubyte16 cand = shiftedM0 & shiftedM1 & m2;
            byte16 nz = notEqualMask!ubyte16(cand, zeroVec);
            uint hits = llvmWasmBitmask16(nz);
            if (hits != 0) {
                ubyte[16] lanes;
                storeUnaligned!ubyte16(cand, &lanes[0]);
                while (hits != 0) {
                    uint lane = cast(uint) llvm_cttz(hits, true);
                    hits &= hits - 1u;
                    uint endPos = pos + lane;
                    if (endPos >= 2) {
                        stats.simdCandidates++;
                        verifyCandidateByte(t, text, textLen, endPos - 2, lanes[lane], &stats);
                    }
                }
            }
            pos += 16;
        }
        while (pos < textLen) {
            ubyte ch = text[pos];
            ubyte m0b = cast(ubyte)(t.loMask[0][ch & 0x0Fu] & t.hiMask[0][(ch >> 4) & 0x0Fu]);
            ubyte m1b = cast(ubyte)(t.loMask[1][ch & 0x0Fu] & t.hiMask[1][(ch >> 4) & 0x0Fu]);
            ubyte m2b = cast(ubyte)(t.loMask[2][ch & 0x0Fu] & t.hiMask[2][(ch >> 4) & 0x0Fu]);
            ubyte cand = cast(ubyte)(prevM0_a & prevM1_b & m2b);
            prevM0_a = prevM0_b;
            prevM0_b = m0b;
            prevM1_b = m1b;
            if (cand != 0 && pos >= 2) {
                stats.simdCandidates++;
                verifyCandidateByte(t, text, textLen, pos - 2, cand, &stats);
            }
            pos++;
        }
    }

    return stats;
}

/**
 * Exact scalar multi-pattern reference oracle used to verify 100% match parity.
 */
MatchStats scanNaiveOracle(const(TeddyScanner)* t, const(ubyte)* text, uint textLen) {
    MatchStats stats;
    stats.totalMatches = 0;
    stats.simdCandidates = 0;
    stats.fpMismatches = 0;
    stats.matchDigest = 0xcbf29ce484222325UL;

    for (uint pos = 0; pos < textLen; pos++) {
        for (uint i = 0; i < t.numPatterns; i++) {
            uint plen = t.patterns[i].len;
            if (pos + plen > textLen) continue;
            bool eq = true;
            for (uint c = 0; c < plen; c++) {
                if (text[pos + c] != t.patterns[i].bytes[c]) {
                    eq = false;
                    break;
                }
            }
            if (eq) {
                stats.totalMatches++;
                stats.matchDigest = mix64(stats.matchDigest, (cast(ulong) pos << 16) | t.patterns[i].id);
            }
        }
    }
    return stats;
}
