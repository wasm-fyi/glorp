// Small Burrows-Wheeler FM-index construction and exact pattern backward-search counting.

export fn benchmark() u32 {
    const n: usize = 96;
    const sigma: usize = 5; // 0='$', 1='A', 2='C', 3='G', 4='T'
    var text: [n]u8 = undefined;
    var text_copy: [n]u8 = undefined;
    var sa: [n]usize = undefined;
    var bwt: [n]u8 = undefined;

    var rng: u32 = 0x3141_5926;
    for (0..n - 1) |i| {
        rng = rng *% 1664525 +% 1013904223;
        text[i] = @as(u8, @truncate((rng >> 24) & 3)) + 1;
    }
    text[n - 1] = 0; // Sentinel '$'

    @memcpy(&text_copy, &text);

    for (0..n) |i| sa[i] = i;

    // Insertion sort cyclic rotations to build suffix array
    for (1..n) |i| {
        const key = sa[i];
        var j: usize = i;
        while (j > 0) {
            const a = sa[j - 1];
            var less = false;
            for (0..n) |off| {
                const ca = text_copy[(a + off) % n];
                const ck = text_copy[(key + off) % n];
                if (ca != ck) {
                    less = ck < ca;
                    break;
                }
            }
            if (!less) break;
            sa[j] = sa[j - 1];
            j -= 1;
        }
        sa[j] = key;
    }

    // Build BWT and C / Occ tables
    var counts: [sigma]usize = @splat(0);
    var occ: [(n + 1) * sigma]usize = @splat(0);

    for (0..n) |i| {
        const prev_idx = if (sa[i] == 0) n - 1 else sa[i] - 1;
        const ch = text_copy[prev_idx];
        bwt[i] = ch;
        counts[ch] += 1;
        for (0..sigma) |c| {
            occ[(i + 1) * sigma + c] = occ[i * sigma + c] + (if (c == ch) @as(usize, 1) else 0);
        }
    }

    var c_table: [sigma]usize = @splat(0);
    var sum: usize = 0;
    for (0..sigma) |c| {
        c_table[c] = sum;
        sum += counts[c];
    }

    // Query 32 3-mer patterns via FM-index backward search
    var acc: u32 = 0x811C_9DC5;
    for (0..32) |q| {
        const p0: usize = (q & 3) + 1;
        const p1: usize = ((q >> 2) & 3) + 1;
        const p2: usize = ((q >> 3) & 3) + 1;
        const pat = [3]usize{ p0, p1, p2 };

        var lo: usize = 0;
        var hi: usize = n;
        var idx: usize = 3;
        while (idx > 0) {
            idx -= 1;
            const c = pat[idx];
            lo = c_table[c] + occ[lo * sigma + c];
            hi = c_table[c] + occ[hi * sigma + c];
            if (lo >= hi) break;
        }
        const matches: u32 = if (hi > lo) @intCast(hi - lo) else 0;
        acc ^= matches +% (@as(u32, @intCast(lo)) << 8);
        acc *%= 0x0100_0193;
    }
    return acc;
}
