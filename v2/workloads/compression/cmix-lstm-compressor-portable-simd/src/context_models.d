module context_models;

import math_fixed;

@nogc nothrow:

extern(C) void* memset(void* dst, int c, size_t n);

/* Stationary bit-counter entry: packs (checksum16, n0_u8, n1_u8) in 32 bits,
   or full 64-bit (tag32, n0_u16, n1_u16) for sparse hash buckets in memory64. */
struct HashBucket64 {
    uint tag;
    ushort n0;
    ushort n1;
}

enum ORD1_SIZE   = 65536UL;
enum ORD2_MASK   = (1UL << 16) - 1UL; /* 65536 buckets */
enum ORD3_MASK   = (1UL << 16) - 1UL;
enum ORD4_MASK   = (1UL << 15) - 1UL; /* 32768 buckets */
enum WORD_MASK   = (1UL << 15) - 1UL;
enum SKIP_MASK   = (1UL << 15) - 1UL;
enum MATCH_HIST  = 16384UL;
enum MATCH_HMASK = (1UL << 14) - 1UL;

struct MultiContextSuite {
@nogc nothrow:
    /* Direct Order-0 (indexed by partial byte c0 in 0..255) */
    ushort[256] ord0_n0;
    ushort[256] ord0_n1;

    /* Direct Order-1 (indexed by (c1 << 8) | c0) */
    ushort[ORD1_SIZE] ord1_n0;
    ushort[ORD1_SIZE] ord1_n1;

    /* Sparse 64-bit-hashed tables for Orders 2, 3, 4, Word, and Skip-Gram */
    HashBucket64[ORD2_MASK + 1] ord2_tbl;
    HashBucket64[ORD3_MASK + 1] ord3_tbl;
    HashBucket64[ORD4_MASK + 1] ord4_tbl;
    HashBucket64[WORD_MASK + 1] word_tbl;
    HashBucket64[SKIP_MASK + 1] skip_tbl;

    /* Indirect StateMap: maps quantized (n0, n1) state -> adaptive 12-bit probability */
    int[512] state_map;

    /* MatchModel: sliding byte history + 3-byte hash table */
    ubyte[MATCH_HIST] hist_buf;
    uint[MATCH_HMASK + 1] match_hash;
    size_t hist_pos;
    size_t match_ptr;
    int match_len;
    ubyte match_expected_byte;

    /* Context rolling state */
    ubyte c1, c2, c3, c4;
    ulong cur_word_hash;
    ulong prev_word_hash;

    /* Cached active 64-bit bucket indices for current bit (for fast update) */
    size_t idx_ord0;
    size_t idx_ord1;
    size_t idx_ord2;
    size_t idx_ord3;
    size_t idx_ord4;
    size_t idx_word;
    size_t idx_skip;
    uint tag_ord2, tag_ord3, tag_ord4, tag_word, tag_skip;
    int last_indirect_state;

    void reset() {
        /* Bulk-memory zeroing across memory64 tables */
        memset(ord0_n0.ptr, 0, ord0_n0.sizeof);
        memset(ord0_n1.ptr, 0, ord0_n1.sizeof);
        memset(ord1_n0.ptr, 0, ord1_n0.sizeof);
        memset(ord1_n1.ptr, 0, ord1_n1.sizeof);
        memset(ord2_tbl.ptr, 0, ord2_tbl.sizeof);
        memset(ord3_tbl.ptr, 0, ord3_tbl.sizeof);
        memset(ord4_tbl.ptr, 0, ord4_tbl.sizeof);
        memset(word_tbl.ptr, 0, word_tbl.sizeof);
        memset(skip_tbl.ptr, 0, skip_tbl.sizeof);
        memset(hist_buf.ptr, 0, hist_buf.sizeof);
        memset(match_hash.ptr, 0xFF, match_hash.sizeof);

        for (int i = 0; i < 512; i++) {
            int b0 = i & 15;
            int b1 = (i >> 4) & 15;
            state_map[i] = ((b1 + 1) * 4096) / (b0 + b1 + 2);
        }

        hist_pos = 0;
        match_ptr = 0;
        match_len = 0;
        match_expected_byte = 0;
        c1 = c2 = c3 = c4 = 0;
        cur_word_hash = 0x811C9DC5UL;
        prev_word_hash = 0x1000193UL;
        last_indirect_state = 0;
    }

    private static int probFromCounts(ushort n0, ushort n1) {
        int a = cast(int)n0;
        int b = cast(int)n1;
        /* Laplace-smoothed probability with mild recency weighting */
        int p = ((b * 2 + 1) * 2048) / (a + b + 1);
        if (p < 1) p = 1;
        if (p > 4095) p = 4095;
        return p;
    }

    private static void bumpCounts(ref ushort n0, ref ushort n1, int bit) {
        if (bit != 0) {
            if (n1 < 60000) n1++;
            if (n0 > 2) n0 = cast(ushort)(n0 - (n0 >> 2));
        } else {
            if (n0 < 60000) n0++;
            if (n1 > 2) n1 = cast(ushort)(n1 - (n1 >> 2));
        }
        if (cast(int)n0 + cast(int)n1 > 2048) {
            n0 = cast(ushort)((n0 >> 1) | (n0 > 0 ? 1 : 0));
            n1 = cast(ushort)((n1 >> 1) | (n1 > 0 ? 1 : 0));
        }
    }

    private static size_t probeBucket(const HashBucket64* tbl, size_t mask, ulong h, out uint tag) {
        tag = cast(uint)(h >> 32) | 1u;
        size_t base = cast(size_t)(h & mask);
        /* 2-way linear probe for collision resistance */
        if (tbl[base].tag == tag || tbl[base].tag == 0) return base;
        size_t alt = (base + 1) & mask;
        if (tbl[alt].tag == tag || tbl[alt].tag == 0) return alt;
        /* Replace whichever bucket has fewer observations */
        uint c_base = cast(uint)tbl[base].n0 + cast(uint)tbl[base].n1;
        uint c_alt  = cast(uint)tbl[alt].n0 + cast(uint)tbl[alt].n1;
        return (c_alt < c_base) ? alt : base;
    }

    private static int readBucketProb(const HashBucket64* tbl, size_t idx, uint tag) {
        if (tbl[idx].tag != tag) return 2048;
        return probFromCounts(tbl[idx].n0, tbl[idx].n1);
    }

    private static void updateBucket(HashBucket64* tbl, size_t idx, uint tag, int bit) {
        if (tbl[idx].tag != tag) {
            tbl[idx].tag = tag;
            tbl[idx].n0 = 0;
            tbl[idx].n1 = 0;
        }
        bumpCounts(tbl[idx].n0, tbl[idx].n1, bit);
    }

    /* Called once at byte boundary before predicting the 8 bits of the next byte */
    void startByte() {
        if (match_len > 0 && match_ptr < hist_pos) {
            match_expected_byte = hist_buf[match_ptr % MATCH_HIST];
        } else {
            match_len = 0;
            match_expected_byte = 0;
        }
    }

    /* Produce 8 context-model bit probabilities in [1..4095] for partial byte c0 (1..255) & bit index bpos (7..0) */
    void predictAll(int c0, int bpos, ref int[8] probs) {
        /* 0: Order-0 */
        idx_ord0 = cast(size_t)(c0 & 255);
        probs[0] = probFromCounts(ord0_n0[idx_ord0], ord0_n1[idx_ord0]);

        /* 1: Order-1 */
        idx_ord1 = (cast(size_t)c1 << 8) | cast(size_t)(c0 & 255);
        probs[1] = probFromCounts(ord1_n0[idx_ord1], ord1_n1[idx_ord1]);

        /* 2: Order-2 sparse hash */
        ulong h2 = mixHash64((cast(ulong)c2 << 16) | (cast(ulong)c1 << 8) | cast(ulong)(c0 & 255));
        idx_ord2 = probeBucket(ord2_tbl.ptr, ORD2_MASK, h2, tag_ord2);
        probs[2] = readBucketProb(ord2_tbl.ptr, idx_ord2, tag_ord2);

        /* 3: Order-3 sparse hash */
        ulong h3 = mixHash64((cast(ulong)c3 << 24) | (cast(ulong)c2 << 16) |
                             (cast(ulong)c1 << 8) | cast(ulong)(c0 & 255));
        idx_ord3 = probeBucket(ord3_tbl.ptr, ORD3_MASK, h3, tag_ord3);
        probs[3] = readBucketProb(ord3_tbl.ptr, idx_ord3, tag_ord3);

        /* 4: Order-4 sparse hash */
        ulong h4 = mixHash64((cast(ulong)c4 << 32) | (cast(ulong)c3 << 24) |
                             (cast(ulong)c2 << 16) | (cast(ulong)c1 << 8) | cast(ulong)(c0 & 255));
        idx_ord4 = probeBucket(ord4_tbl.ptr, ORD4_MASK, h4, tag_ord4);
        probs[4] = readBucketProb(ord4_tbl.ptr, idx_ord4, tag_ord4);

        /* 5: Word-context sparse hash */
        ulong hw = mixHash64(cur_word_hash ^ (prev_word_hash * 0x9E3779B97F4A7C15UL) ^ cast(ulong)(c0 & 255));
        idx_word = probeBucket(word_tbl.ptr, WORD_MASK, hw, tag_word);
        probs[5] = readBucketProb(word_tbl.ptr, idx_word, tag_word);

        /* 6: MatchModel prediction */
        if (match_len > 0) {
            /* Verify prefix bits already observed match expected byte */
            int shift = bpos + 1;
            int expected_prefix = (1 << (7 - bpos)) | (cast(int)match_expected_byte >> shift);
            if (expected_prefix != c0) {
                match_len = 0;
                probs[6] = 2048;
            } else {
                int mbit = (cast(int)match_expected_byte >> bpos) & 1;
                int conf = match_len < 24 ? match_len : 24;
                int delta = (2000 * conf) / (conf + 2);
                probs[6] = mbit != 0 ? (2048 + delta) : (2048 - delta);
                if (probs[6] < 16) probs[6] = 16;
                if (probs[6] > 4080) probs[6] = 4080;
            }
        } else {
            probs[6] = 2048;
        }

        /* 7: Skip-gram (c3, c1, c0) + Indirect StateMap */
        ulong hs = mixHash64((cast(ulong)c3 << 16) | (cast(ulong)c1 << 8) |
                             cast(ulong)(c0 & 255) ^ 0x517CC1B727220A95UL);
        idx_skip = probeBucket(skip_tbl.ptr, SKIP_MASK, hs, tag_skip);
        int q0 = 0, q1 = 0;
        if (skip_tbl[idx_skip].tag == tag_skip) {
            q0 = skip_tbl[idx_skip].n0;
            q1 = skip_tbl[idx_skip].n1;
            if (q0 > 15) q0 = 15;
            if (q1 > 15) q1 = 15;
        }
        int sidx = ((bpos & 1) << 8) | (q1 << 4) | q0;
        last_indirect_state = sidx;
        probs[7] = state_map[sidx];
    }

    /* Update all 8 models after observing ground-truth bit */
    void updateBit(int bit) {
        bumpCounts(ord0_n0[idx_ord0], ord0_n1[idx_ord0], bit);
        bumpCounts(ord1_n0[idx_ord1], ord1_n1[idx_ord1], bit);
        updateBucket(ord2_tbl.ptr, idx_ord2, tag_ord2, bit);
        updateBucket(ord3_tbl.ptr, idx_ord3, tag_ord3, bit);
        updateBucket(ord4_tbl.ptr, idx_ord4, tag_ord4, bit);
        updateBucket(word_tbl.ptr, idx_word, tag_word, bit);
        updateBucket(skip_tbl.ptr, idx_skip, tag_skip, bit);

        /* Adaptive StateMap update */
        int target = bit != 0 ? 4095 : 1;
        int cur = state_map[last_indirect_state];
        cur += (target - cur) >> 4;
        if (cur < 1) cur = 1;
        if (cur > 4095) cur = 4095;
        state_map[last_indirect_state] = cur;
    }

    /* Update byte history, rolling contexts, word hash, and MatchModel after completing byte b */
    void finishByte(ubyte b) {
        /* Advance active match or search hash table for new 3-byte match */
        if (match_len > 0) {
            if (b == match_expected_byte) {
                match_ptr++;
                if (match_len < 255) match_len++;
            } else {
                match_len = 0;
            }
        }

        size_t pos = hist_pos;
        hist_buf[pos % MATCH_HIST] = b;
        hist_pos++;

        if (hist_pos >= 4) {
            ulong mh = mixHash64((cast(ulong)c2 << 16) | (cast(ulong)c1 << 8) | cast(ulong)b);
            size_t slot = cast(size_t)(mh & MATCH_HMASK);
            uint prev_pos = match_hash[slot];
            match_hash[slot] = cast(uint)pos;

            if (match_len == 0 && prev_pos != 0xFFFFFFFFu && prev_pos < pos && (pos - prev_pos) < MATCH_HIST - 8) {
                /* Check 3-byte confirmation */
                size_t p = cast(size_t)prev_pos;
                if (hist_buf[p % MATCH_HIST] == b &&
                    hist_buf[(p - 1) % MATCH_HIST] == c1 &&
                    hist_buf[(p - 2) % MATCH_HIST] == c2) {
                    match_ptr = p + 1;
                    match_len = 3;
                }
            }
        }

        /* Word hash update (ASCII alnum/underscore extends word, else starts new word) */
        bool is_word = (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') ||
                       (b >= '0' && b <= '9') || (b == '_');
        if (is_word) {
            cur_word_hash = fnv1a64Step(cur_word_hash, b);
        } else {
            if (cur_word_hash != 0x811C9DC5UL) {
                prev_word_hash = cur_word_hash;
                cur_word_hash = 0x811C9DC5UL;
            }
            prev_word_hash = fnv1a64Step(prev_word_hash, b);
        }

        c4 = c3;
        c3 = c2;
        c2 = c1;
        c1 = b;
    }

    int mixerContext(int bpos) const {
        int bclass = 0;
        if (c1 >= 'a' && c1 <= 'z') bclass = 1;
        else if (c1 >= '0' && c1 <= '9') bclass = 2;
        else if (c1 == ' ' || c1 == '\n' || c1 == '\t') bclass = 3;
        int mflag = match_len > 0 ? 1 : 0;
        return ((mflag << 5) | (bclass << 3) | (bpos & 7)) & 63;
    }
}
