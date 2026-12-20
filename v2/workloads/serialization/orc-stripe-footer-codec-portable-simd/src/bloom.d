module bloom;

import orc_types;
import protobuf;

/// Apache ORC Bloom Filter (Kirsch-Mitzenmacher double hashing over 64-bit word bitset)
/// Uses official ORC Thomas Wang 64-bit integer hash for BIGINT/INT and Murmur3-64 for UTF-8 strings.
enum uint BLOOM_WORDS = 32; // 2048 bits per row-group Bloom filter (~8 bits/row at 256-row stride)
enum uint BLOOM_BITS = BLOOM_WORDS * 64;
enum uint BLOOM_K = 5;

struct OrcBloomFilter {
    uint numHashFuncs;
    ulong[BLOOM_WORDS] bits;

@nogc nothrow:
    void initFilter() {
        numHashFuncs = BLOOM_K;
        memset(bits.ptr, 0, BLOOM_WORDS * ulong.sizeof);
    }

    static ulong hashLong64(long v) {
        ulong key = cast(ulong) v;
        key = (~key) + (key << 21);
        key = key ^ (key >> 24);
        key = (key + (key << 3)) + (key << 8);
        key = key ^ (key >> 14);
        key = (key + (key << 2)) + (key << 4);
        key = key ^ (key >> 28);
        key = key + (key << 31);
        return key;
    }

    static ulong murmur3_64(const(ubyte)* data, size_t len) {
        enum ulong M = 0xc6a4a7935bd1e995UL;
        enum uint R = 47;
        ulong h = 104729UL ^ (cast(ulong) len * M);
        size_t blocks = len / 8;
        for (size_t i = 0; i < blocks; i++) {
            size_t o = i * 8;
            ulong k = cast(ulong) data[o + 0]
                | (cast(ulong) data[o + 1] << 8)
                | (cast(ulong) data[o + 2] << 16)
                | (cast(ulong) data[o + 3] << 24)
                | (cast(ulong) data[o + 4] << 32)
                | (cast(ulong) data[o + 5] << 40)
                | (cast(ulong) data[o + 6] << 48)
                | (cast(ulong) data[o + 7] << 56);
            k *= M;
            k ^= k >> R;
            k *= M;
            h ^= k;
            h *= M;
        }
        const(ubyte)* tail = data + blocks * 8;
        size_t rem = len & 7;
        ulong t = 0;
        for (size_t i = 0; i < rem; i++) {
            t |= (cast(ulong) tail[i]) << (i * 8);
        }
        if (rem > 0) {
            h ^= t;
            h *= M;
        }
        h ^= h >> R;
        h *= M;
        h ^= h >> R;
        return h;
    }

    void addHash(ulong h64) {
        uint h1 = cast(uint)(h64 & 0xFFFFFFFFUL);
        uint h2 = cast(uint)(h64 >> 32);
        for (uint i = 1; i <= numHashFuncs; i++) {
            uint combined = h1 + i * h2;
            uint bitPos = combined & (BLOOM_BITS - 1);
            bits[bitPos >> 6] |= (1UL << (bitPos & 63));
        }
    }

    bool testHash(ulong h64) const {
        uint h1 = cast(uint)(h64 & 0xFFFFFFFFUL);
        uint h2 = cast(uint)(h64 >> 32);
        for (uint i = 1; i <= numHashFuncs; i++) {
            uint combined = h1 + i * h2;
            uint bitPos = combined & (BLOOM_BITS - 1);
            if ((bits[bitPos >> 6] & (1UL << (bitPos & 63))) == 0) {
                return false;
            }
        }
        return true;
    }

    void addLong(long v) {
        addHash(hashLong64(v));
    }

    bool testLong(long v) const {
        return testHash(hashLong64(v));
    }

    void addString(const(ubyte)* s, size_t n) {
        addHash(murmur3_64(s, n));
    }

    bool testString(const(ubyte)* s, size_t n) const {
        return testHash(murmur3_64(s, n));
    }

    void encodeProto(ref ByteBuf outBuf) const {
        pbWriteUint64(outBuf, 1, numHashFuncs);
        pbWritePackedFixed64(outBuf, 2, bits.ptr, BLOOM_WORDS);
    }

    bool decodeProto(const(ubyte)* data, size_t len) {
        initFilter();
        PbReader r;
        r.init(data, len);
        while (!r.eof()) {
            uint f;
            WireType wt;
            if (!r.readTag(f, wt)) return false;
            if (f == 1 && wt == WireType.VARINT) {
                ulong k;
                if (!r.readVarint(k)) return false;
                numHashFuncs = cast(uint) k;
            } else if (f == 2 && wt == WireType.LEN_DELIM) {
                const(ubyte)* sp;
                size_t sn;
                if (!r.readBytes(sp, sn)) return false;
                size_t words = sn / 8;
                if (words > BLOOM_WORDS) words = BLOOM_WORDS;
                for (size_t i = 0; i < words; i++) {
                    size_t o = i * 8;
                    bits[i] = cast(ulong) sp[o + 0]
                        | (cast(ulong) sp[o + 1] << 8)
                        | (cast(ulong) sp[o + 2] << 16)
                        | (cast(ulong) sp[o + 3] << 24)
                        | (cast(ulong) sp[o + 4] << 32)
                        | (cast(ulong) sp[o + 5] << 40)
                        | (cast(ulong) sp[o + 6] << 48)
                        | (cast(ulong) sp[o + 7] << 56);
                }
            } else {
                if (!r.skipField(wt)) return false;
            }
        }
        return true;
    }
}
