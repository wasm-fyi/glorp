module rank9;

import bitops;

extern(C) @nogc nothrow:

enum uint MAX_BITS = 131_072;
enum uint MAX_WORDS = MAX_BITS / 64;        // 2048 words (16 KB)
enum uint MAX_BLOCKS = (MAX_WORDS / 8) + 1; // 257 L1/L2 blocks
enum uint SELECT_SHIFT = 10;                // sample every 1024th set bit
enum uint MAX_SAMPLES = (MAX_BITS >> SELECT_SHIFT) + 2;

struct Rank9Block {
    ulong l1;
    ulong l2;
}

struct Rank9Index {
    ulong[MAX_WORDS] words;
    Rank9Block[MAX_BLOCKS] blocks;
    uint[MAX_SAMPLES] select_samples;
    uint num_bits;
    uint num_words;
    uint num_blocks;
    uint num_samples;
    ulong total_ones;
}

void rank9_init(Rank9Index* idx, uint num_bits) {
    if (num_bits > MAX_BITS) num_bits = MAX_BITS;
    idx.num_bits = num_bits;
    idx.num_words = (num_bits + 63) / 64;
    // Pad to a multiple of 8 words for full Rank9 block coverage
    uint padded_words = ((idx.num_words + 7) / 8) * 8;
    for (uint i = 0; i < padded_words; i++) {
        idx.words[i] = 0;
    }
    idx.num_blocks = (padded_words / 8) + 1;
    idx.num_samples = 0;
    idx.total_ones = 0;
}

void rank9_set_word(Rank9Index* idx, uint word_idx, ulong val) {
    if (word_idx < idx.num_words) {
        idx.words[word_idx] = val;
    }
}

void rank9_build(Rank9Index* idx) {
    // Mask trailing bits in final word if num_bits is not a multiple of 64
    uint rem_bits = idx.num_bits & 63;
    if (rem_bits != 0 && idx.num_words > 0) {
        idx.words[idx.num_words - 1] &= (1UL << rem_bits) - 1UL;
    }

    uint real_blocks = (idx.num_words + 7) / 8;
    ulong running = 0;
    uint next_sample_k = 0;
    idx.num_samples = 0;

    for (uint b = 0; b < real_blocks; b++) {
        idx.blocks[b].l1 = running;
        ulong l2 = 0;
        ulong block_sum = 0;
        uint base_w = b * 8;

        for (uint j = 0; j < 8; j++) {
            if (j > 0) {
                l2 |= (block_sum & 0x1FFUL) << ((j - 1) * 9);
            }
            uint pc = popcount64(idx.words[base_w + j]);
            ulong word_start = running + block_sum;
            ulong word_end = word_start + pc;
            while (next_sample_k < word_end) {
                if (idx.num_samples < MAX_SAMPLES) {
                    idx.select_samples[idx.num_samples++] = b;
                }
                next_sample_k += (1U << SELECT_SHIFT);
            }
            block_sum += pc;
        }
        idx.blocks[b].l2 = l2;
        running += block_sum;
    }

    // Sentinel block for boundary safety
    idx.blocks[real_blocks].l1 = running;
    idx.blocks[real_blocks].l2 = 0;
    idx.num_blocks = real_blocks + 1;
    idx.total_ones = running;
}

private ulong l2_get(ulong l2, uint sub) pure {
    return (sub == 0) ? 0UL : ((l2 >> ((sub - 1) * 9)) & 0x1FFUL);
}

// Number of 1-bits in [0, pos)
ulong rank9_rank1(const Rank9Index* idx, uint pos) {
    if (pos >= idx.num_bits) return idx.total_ones;
    uint word_idx = pos >> 6;
    uint block_idx = word_idx >> 3;
    uint sub_idx = word_idx & 7;
    uint bit_idx = pos & 63;
    ulong mask = (1UL << bit_idx) - 1UL;

    const Rank9Block* blk = &idx.blocks[block_idx];
    ulong l2_off = l2_get(blk.l2, sub_idx);
    return blk.l1 + l2_off + popcount64(idx.words[word_idx] & mask);
}

// Number of 0-bits in [0, pos)
ulong rank9_rank0(const Rank9Index* idx, uint pos) {
    if (pos > idx.num_bits) pos = idx.num_bits;
    return cast(ulong)pos - rank9_rank1(idx, pos);
}

// Index (0-based) of the k-th 1-bit (0 <= k < total_ones)
uint rank9_select1(const Rank9Index* idx, ulong k) {
    if (k >= idx.total_ones) return idx.num_bits;

    uint s_idx = cast(uint)(k >> SELECT_SHIFT);
    uint lo = (s_idx < idx.num_samples) ? idx.select_samples[s_idx] : 0;
    uint hi = (s_idx + 1 < idx.num_samples) ? idx.select_samples[s_idx + 1] : (idx.num_blocks - 2);

    while (lo < hi) {
        uint mid = lo + ((hi - lo + 1) >> 1);
        if (idx.blocks[mid].l1 <= k) {
            lo = mid;
        } else {
            hi = mid - 1;
        }
    }

    const Rank9Block* blk = &idx.blocks[lo];
    ulong rem = k - blk.l1;

    // Locate sub-word inside 8-word superblock via L2 9-bit offsets
    uint sub = 0;
    ulong l2 = blk.l2;
    if (l2_get(l2, 4) <= rem) sub = 4;
    if (sub + 2 < 8 && l2_get(l2, sub + 2) <= rem) sub += 2;
    if (sub + 1 < 8 && l2_get(l2, sub + 1) <= rem) sub += 1;

    rem -= l2_get(l2, sub);
    uint word_idx = (lo << 3) + sub;
    uint bit_off = select_in_word(idx.words[word_idx], cast(uint)rem);
    return (word_idx << 6) + bit_off;
}
