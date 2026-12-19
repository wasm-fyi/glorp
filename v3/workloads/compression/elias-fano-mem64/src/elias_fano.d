module elias_fano;

import ef_types;
import bitvec64;

@nogc nothrow:

/// Build Elias-Fano compressed representation for monotone `seq[0..n]` < `universe`.
/// Returns true on success; returns false if `ef_validate_monotone_exn` catches an invariant violation.
bool ef_build(EliasFano* ef, const(ulong)* seq, ulong n, ulong universe, ulong* out_exn_code) {
    ulong exn = ef_validate_monotone_exn(seq, n, universe);
    if (exn != 0) {
        if (out_exn_code !is null) *out_exn_code = exn;
        return false;
    }

    memset(ef, 0, EliasFano.sizeof);
    ef.n = n;
    ef.universe = universe;

    if (n == 0) return true;

    // Optimal split point: l = floor(log2(U / n))
    ulong ratio = universe / n;
    uint l = (ratio > 1) ? floor_log2_64(ratio) : 0;
    if (l > 56) l = 56;
    ef.l = l;
    ef.lower_mask = (l == 0) ? 0UL : ((1UL << l) - 1UL);

    // Allocate lower-bits array (with 1 guard word)
    ulong total_lower_bits = n * cast(ulong)l;
    ef.lower_num_words = (total_lower_bits + 63UL) / 64UL + 1UL;
    ef.lower_words = cast(ulong*)glorp_calloc(ef.lower_num_words, ulong.sizeof);

    // Upper bits bitvector size: max_upper + n + 1 bits
    ulong max_upper = (universe - 1UL) >> l;
    ef.upper_num_bits = max_upper + n + 2UL;
    ef.upper_num_words = (ef.upper_num_bits + 63UL) / 64UL + 1UL;
    ef.upper_words = cast(ulong*)glorp_calloc(ef.upper_num_words, ulong.sizeof);

    // Populate lower bits & upper unary bits
    ulong bit_cursor = 0;
    for (ulong i = 0; i < n; i++) {
        ulong val = seq[i];
        if (l > 0) {
            set_bits64(ef.lower_words, bit_cursor, l, val & ef.lower_mask);
            bit_cursor += l;
        }
        ulong high = val >> l;
        set_bit64(ef.upper_words, high + i);
    }

    // Build Rank-1 superblock directory (every 512 bits = 8 words)
    ef.rank1_count = (ef.upper_num_words + 7UL) / 8UL + 1UL;
    ef.rank1_super = cast(ulong*)glorp_calloc(ef.rank1_count, ulong.sizeof);

    // Build Select-1 and Select-0 sample directories
    ulong max_s1 = (n + SELECT_QUANTUM - 1UL) / SELECT_QUANTUM + 1UL;
    ulong num_zeros = ef.upper_num_bits - n;
    ulong max_s0 = (num_zeros + SELECT_QUANTUM - 1UL) / SELECT_QUANTUM + 1UL;
    ef.select1_samples = cast(ulong*)glorp_calloc(max_s1, ulong.sizeof);
    ef.select0_samples = cast(ulong*)glorp_calloc(max_s0, ulong.sizeof);

    ulong ones_seen = 0;
    ulong zeros_seen = 0;
    ulong s1_idx = 0;
    ulong s0_idx = 0;
    ulong next_s1_target = 0;
    ulong next_s0_target = 0;

    for (ulong w = 0; w < ef.upper_num_words; w++) {
        if ((w & 7UL) == 0) {
            ef.rank1_super[w >> 3] = ones_seen;
        }
        ulong word = ef.upper_words[w];
        uint p1 = popcnt64(word);
        uint p0 = 64u - p1;

        while (ones_seen + p1 > next_s1_target && s1_idx < max_s1) {
            uint rem = cast(uint)(next_s1_target - ones_seen);
            ef.select1_samples[s1_idx++] = (w << 6) + select_in_word64(word, rem);
            next_s1_target += SELECT_QUANTUM;
        }

        ulong inv_word = ~word;
        while (zeros_seen + p0 > next_s0_target && s0_idx < max_s0) {
            uint rem0 = cast(uint)(next_s0_target - zeros_seen);
            ulong pos0 = (w << 6) + select_in_word64(inv_word, rem0);
            if (pos0 < ef.upper_num_bits) {
                ef.select0_samples[s0_idx++] = pos0;
            }
            next_s0_target += SELECT_QUANTUM;
        }

        ones_seen += p1;
        zeros_seen += p0;
    }
    ef.select1_count = s1_idx;
    ef.select0_count = s0_idx;
    return true;
}

/// Select position of the `k`-th (0-indexed) `1` bit in upper bitvector `H`.
pragma(inline, true)
ulong ef_select1(const(EliasFano)* ef, ulong k) {
    ulong sample_idx = k / SELECT_QUANTUM;
    ulong pos = ef.select1_samples[sample_idx];
    ulong rem = k - sample_idx * SELECT_QUANTUM;
    if (rem == 0) return pos;

    ulong word_idx = pos >> 6;
    uint bit_off = cast(uint)(pos & 63UL);
    // Mask out bits <= bit_off so we count strictly after the sample bit
    ulong cur = (bit_off == 63u) ? 0UL : (ef.upper_words[word_idx] & (~0UL << (bit_off + 1u)));

    while (true) {
        uint pc = popcnt64(cur);
        if (rem <= pc) {
            return (word_idx << 6) + select_in_word64(cur, cast(uint)(rem - 1UL));
        }
        rem -= pc;
        word_idx++;
        cur = ef.upper_words[word_idx];
    }
}

/// Select position of the `k`-th (0-indexed) `0` bit in upper bitvector `H`.
pragma(inline, true)
ulong ef_select0(const(EliasFano)* ef, ulong k) {
    if (k == 0) {
        // Find very first 0 bit
        ulong w = 0;
        while (w < ef.upper_num_words) {
            ulong inv = ~ef.upper_words[w];
            if (inv != 0) return (w << 6) + ctz64(inv);
            w++;
        }
        return ef.upper_num_bits;
    }
    ulong sample_idx = k / SELECT_QUANTUM;
    if (sample_idx >= ef.select0_count) sample_idx = ef.select0_count - 1UL;
    ulong pos = ef.select0_samples[sample_idx];
    ulong rem = k - sample_idx * SELECT_QUANTUM;
    if (rem == 0) return pos;

    ulong word_idx = pos >> 6;
    uint bit_off = cast(uint)(pos & 63UL);
    ulong inv = (bit_off == 63u) ? 0UL : ((~ef.upper_words[word_idx]) & (~0UL << (bit_off + 1u)));

    while (true) {
        uint pc = popcnt64(inv);
        if (rem <= pc) {
            return (word_idx << 6) + select_in_word64(inv, cast(uint)(rem - 1UL));
        }
        rem -= pc;
        word_idx++;
        inv = ~ef.upper_words[word_idx];
    }
}

/// Count number of `1` bits strictly before `pos` in `H`.
ulong ef_rank1(const(EliasFano)* ef, ulong pos) {
    if (pos == 0) return 0;
    ulong word_idx = pos >> 6;
    ulong super_idx = word_idx >> 3;
    ulong count = ef.rank1_super[super_idx];
    ulong w = super_idx << 3;
    while (w < word_idx) {
        count += popcnt64(ef.upper_words[w]);
        w++;
    }
    uint bit_off = cast(uint)(pos & 63UL);
    if (bit_off > 0) {
        count += popcnt64(ef.upper_words[word_idx] & ((1UL << bit_off) - 1UL));
    }
    return count;
}

/// O(1) random access to element `i` (0 <= i < n).
ulong ef_access(const(EliasFano)* ef, ulong i) {
    ulong pos = ef_select1(ef, i);
    ulong high = pos - i;
    ulong low = (ef.l > 0) ? get_bits64(ef.lower_words, i * cast(ulong)ef.l, ef.l) : 0UL;
    return (high << ef.l) | low;
}

/// Succinct predecessor/successor query: finds smallest index `idx` with `seq[idx] >= key`.
/// Returns true if found, false if `key > seq[n - 1]`.
bool ef_next_geq(const(EliasFano)* ef, ulong key, ulong* out_idx, ulong* out_val) {
    if (ef.n == 0) return false;
    ulong high_target = key >> ef.l;
    ulong low_target = key & ef.lower_mask;

    // Position in H right after `high_target` zeros
    ulong pos = (high_target == 0) ? 0UL : (ef_select0(ef, high_target - 1UL) + 1UL);
    if (pos >= ef.upper_num_bits) return false;

    // Number of elements strictly smaller in upper bits = rank1(pos)
    ulong idx = pos - high_target;
    if (idx >= ef.n) return false;

    // Scan elements in the matching upper-bit bucket while upper == high_target
    ulong word_idx = pos >> 6;
    uint bit_off = cast(uint)(pos & 63UL);
    ulong word = ef.upper_words[word_idx] >> bit_off;

    while (idx < ef.n) {
        // Check current bit at (word_idx, bit_off)
        if ((word & 1UL) == 0) {
            // Entered a strictly larger upper-bit bucket! First element in next bucket is >= key
            ulong next_pos = ef_select1(ef, idx);
            ulong next_high = next_pos - idx;
            ulong next_low = (ef.l > 0) ? get_bits64(ef.lower_words, idx * cast(ulong)ef.l, ef.l) : 0UL;
            *out_idx = idx;
            *out_val = (next_high << ef.l) | next_low;
            return true;
        }
        ulong cand_low = (ef.l > 0) ? get_bits64(ef.lower_words, idx * cast(ulong)ef.l, ef.l) : 0UL;
        if (cand_low >= low_target) {
            *out_idx = idx;
            *out_val = (high_target << ef.l) | cand_low;
            return true;
        }
        idx++;
        bit_off++;
        if (bit_off == 64u) {
            bit_off = 0;
            word_idx++;
            word = ef.upper_words[word_idx];
        } else {
            word >>= 1;
        }
    }
    return false;
}

/// Sequential full decode of all n elements into `out[0..n]`.
void ef_decode_all(const(EliasFano)* ef, ulong* out_arr) {
    if (ef.n == 0) return;
    ulong n = ef.n;
    uint l = ef.l;
    ulong lower_bit = 0;
    ulong i = 0;
    ulong w = 0;
    ulong base_bit = 0;

    while (i < n) {
        ulong word = ef.upper_words[w];
        while (word != 0 && i < n) {
            uint tz = ctz64(word);
            ulong pos = base_bit + cast(ulong)tz;
            ulong high = pos - i;
            ulong low = (l > 0) ? get_bits64(ef.lower_words, lower_bit, l) : 0UL;
            out_arr[i] = (high << l) | low;
            lower_bit += l;
            i++;
            word &= (word - 1UL);
        }
        w++;
        base_bit += 64UL;
    }
}

/// Total compressed size in bits (lower + upper + select1 + select0 + rank1).
ulong ef_total_bits(const(EliasFano)* ef) {
    ulong data_bits = ef.n * cast(ulong)ef.l + ef.upper_num_bits;
    ulong dir_bits = (ef.select1_count + ef.select0_count + ef.rank1_count) * 64UL;
    return data_bits + dir_bits;
}
