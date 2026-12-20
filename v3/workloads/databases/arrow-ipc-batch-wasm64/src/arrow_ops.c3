module arrow_ops;

import ipc;

alias Char16 = char[<16>];
alias Int4 = int[<4>];
alias Ulong2 = ulong[<2>];

struct QueryAgg {
    long total_cents;
    long min_id;
    long max_id;
    uint matched_rows;
    uint valid_rows;
}

// 4-bit popcount lookup using SIMD128 byte-parallel mask & nibble summation
fn uint count_valid_bits_simd(char* bitmap, usz num_rows) {
    usz full_bytes = num_rows >> 3;
    usz rem_bits = num_rows & 7;
    uint total = 0;

    Ulong2 m1 = { 0x5555555555555555, 0x5555555555555555 };
    Ulong2 m2 = { 0x3333333333333333, 0x3333333333333333 };
    Ulong2 m4 = { 0x0f0f0f0f0f0f0f0f, 0x0f0f0f0f0f0f0f0f };
    Ulong2 mul = { 0x0101010101010101, 0x0101010101010101 };

    usz i = 0;
    for (; i + 16 <= full_bytes; i += 16) {
        Ulong2 x = *(Ulong2*)(bitmap + i);
        x = x - ((x >> 1) & m1);
        x = (x & m2) + ((x >> 2) & m2);
        x = (x + (x >> 4)) & m4;
        Ulong2 counts = (x * mul) >> 56;
        total += (uint)(counts[0] + counts[1]);
    }
    for (; i < full_bytes; i++) {
        char b = bitmap[i];
        for (int bit = 0; bit < 8; bit++) {
            total += (uint)((b >> bit) & 1);
        }
    }
    if (rem_bits > 0) {
        char last = bitmap[full_bytes];
        for (usz bit = 0; bit < rem_bits; bit++) {
            total += (uint)((last >> bit) & 1);
        }
    }
    return total;
}

// SIMD128 byte-chunk scanner checking if 16-byte aligned slice contains target byte
fn bool simd_has_byte16(char* p, usz len, char target) @inline {
    Char16 needle = {
        target, target, target, target, target, target, target, target,
        target, target, target, target, target, target, target, target
    };
    usz i = 0;
    for (; i + 16 <= len; i += 16) {
        Char16 chunk = *(Char16*)(p + i);
        Char16 cmp = (Char16)(chunk == needle);
        Ulong2* up = (Ulong2*)&cmp;
        if (((*up)[0] | (*up)[1]) != 0) return true;
    }
    for (; i < len; i++) {
        if (p[i] == target) return true;
    }
    return false;
}

fn bool is_valid(char* bitmap, usz row) @inline {
    return ((bitmap[row >> 3] >> (row & 7)) & 1) != 0;
}

// Sign-extending int16 tag hash into 64-bit accumulator (exercises sign-extension opcodes)
fn long sign_extend_tag_score(short s) @noinline {
    return (long)s;
}

// Saturating float-to-int clamping for Arrow Float64 -> int32 cents (exercises nontrapping-fptoint)
fn int clamp_cents(double val) @noinline {
    double scaled = val * 100.0;
    if (scaled > 2147483000.0) scaled = 2147483000.0;
    if (scaled < -2147483000.0) scaled = -2147483000.0;
    return (int)scaled;
}

alias RowPredicate = fn bool(ipc::RecordBatchView*, ipc::DictStore*, usz);

fn bool pred_region_eu_or_us(ipc::RecordBatchView* b, ipc::DictStore* dict, usz row) {
    if (!is_valid(b.col1_valid, row)) return false;
    int didx = b.col1_idx[row];
    if (didx < 0 || didx >= dict.count) return false;
    int off = dict.offsets[didx];
    int next = dict.offsets[didx + 1];
    if (next - off < 2) return false;
    char c0 = dict.bytes[off];
    char c1 = dict.bytes[off + 1];
    return (c0 == 'E' && c1 == 'U') || (c0 == 'U' && c1 == 'S');
}

fn bool pred_utf8_has_sep(ipc::RecordBatchView* b, ipc::DictStore* dict, usz row) {
    if (!is_valid(b.col3_valid, row)) return false;
    int s = b.col3_offsets[row];
    int e = b.col3_offsets[row + 1];
    if (e <= s) return false;
    return simd_has_byte16(b.col3_bytes + s, (usz)(e - s), ':');
}

fn QueryAgg evaluate_batch(
    ipc::RecordBatchView* b,
    ipc::DictStore* dict,
    RowPredicate pred,
    long[32]* group_sums
) {
    QueryAgg agg;
    agg.total_cents = 0;
    agg.min_id = 0x7fffffffffffffff;
    agg.max_id = -0x7fffffffffffffff - 1;
    agg.matched_rows = 0;
    agg.valid_rows = 0;

    usz n = (usz)b.num_rows;
    for (usz row = 0; row < n; row++) {
        bool v0 = is_valid(b.col0_valid, row);
        bool v2 = is_valid(b.col2_valid, row);
        if (!v0 || !v2) continue;
        agg.valid_rows++;

        if (!pred(b, dict, row)) continue;

        long id = b.col0_vals[row];
        int cents = clamp_cents(b.col2_vals[row]);

        // Incorporate Utf8 slice sign-extended tag & length check
        long extra = 0;
        if (is_valid(b.col3_valid, row)) {
            int s = b.col3_offsets[row];
            int e = b.col3_offsets[row + 1];
            if (e > s + 1) {
                short packed = (short)(((int)b.col3_bytes[s] << 8) | (int)b.col3_bytes[s + 1]);
                extra = sign_extend_tag_score(packed) + (long)(e - s);
            }
        }

        long contrib = (long)cents + extra;
        agg.total_cents += contrib;
        if (id < agg.min_id) agg.min_id = id;
        if (id > agg.max_id) agg.max_id = id;
        agg.matched_rows++;

        if (is_valid(b.col1_valid, row)) {
            int didx = b.col1_idx[row] & 31;
            (*group_sums)[didx] += contrib;
        }
    }
    return agg;
}
