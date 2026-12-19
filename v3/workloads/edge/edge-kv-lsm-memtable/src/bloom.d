module bloom;

import arena;

@nogc nothrow:

enum uint BLOOM_WORDS = 32; // 2048 bits per SSTable bloom filter
enum uint BLOOM_BITS = BLOOM_WORDS * 64;
enum uint BLOOM_K = 7;

struct BloomFilter {
    @nogc nothrow:
    ulong[BLOOM_WORDS] words;

    void clear() {
        for (uint i = 0; i < BLOOM_WORDS; i++) words[i] = 0;
    }

    void add(const(ubyte)[] key) {
        ulong h1 = hashBytes64(key, 0x1234_5678_9ABC_DEF0UL);
        ulong h2 = hashBytes64(key, 0xFEDC_BA98_7654_3210UL) | 1UL;
        for (uint i = 0; i < BLOOM_K; i++) {
            ulong bit = (h1 + cast(ulong)i * h2) & (BLOOM_BITS - 1);
            words[bit >> 6] |= (1UL << (bit & 63));
        }
    }

    bool mayContain(const(ubyte)[] key) const {
        ulong h1 = hashBytes64(key, 0x1234_5678_9ABC_DEF0UL);
        ulong h2 = hashBytes64(key, 0xFEDC_BA98_7654_3210UL) | 1UL;
        for (uint i = 0; i < BLOOM_K; i++) {
            ulong bit = (h1 + cast(ulong)i * h2) & (BLOOM_BITS - 1);
            if ((words[bit >> 6] & (1UL << (bit & 63))) == 0) {
                return false;
            }
        }
        return true;
    }
}
