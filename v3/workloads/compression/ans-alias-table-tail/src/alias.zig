pub const ALPHABET: usize = 64;
pub const BUCKET_CAP: u32 = 64;
pub const PROB_BITS: u5 = 12;
pub const PROB_SCALE: u32 = 1 << PROB_BITS; // 4096

pub const AliasEntry = extern struct {
    thresh: u16,
    alias_sym: u16,
    alias_base: u16,
    pad: u16,
};

pub const AliasTable = struct {
    entries: [ALPHABET]AliasEntry,
    freq: [ALPHABET]u32,
    cum: [ALPHABET]u32,
    encode_slot: [PROB_SCALE]u16,

    pub fn build(raw_counts: *const [ALPHABET]u32) AliasTable {
        var tbl: AliasTable = undefined;

        // Quantize counts to sum exactly to PROB_SCALE (4096), each >= 1
        var total: u64 = 0;
        for (raw_counts) |c| total += @max(c, 1);

        var sum: u32 = 0;
        var max_sym: usize = 0;
        var max_val: u32 = 0;
        for (0..ALPHABET) |i| {
            const c = @max(raw_counts[i], 1);
            var q: u32 = @intCast((@as(u64, c) * PROB_SCALE) / total);
            if (q == 0) q = 1;
            tbl.freq[i] = q;
            sum += q;
            if (q > max_val) {
                max_val = q;
                max_sym = i;
            }
        }
        while (sum < PROB_SCALE) {
            tbl.freq[max_sym] += 1;
            sum += 1;
        }
        while (sum > PROB_SCALE) {
            var adjusted = false;
            for (0..ALPHABET) |i| {
                if (tbl.freq[i] > 1 and sum > PROB_SCALE) {
                    tbl.freq[i] -= 1;
                    sum -= 1;
                    adjusted = true;
                }
            }
            if (!adjusted) break;
        }

        // Prefix sums for encoding lookup
        var acc: u32 = 0;
        for (0..ALPHABET) |i| {
            tbl.cum[i] = acc;
            acc += tbl.freq[i];
        }

        // Walker / Vose Alias construction
        var work: [ALPHABET]u32 = tbl.freq;
        var small: [ALPHABET]usize = undefined;
        var large: [ALPHABET]usize = undefined;
        var ns: usize = 0;
        var nl: usize = 0;

        for (0..ALPHABET) |i| {
            if (work[i] < BUCKET_CAP) {
                small[ns] = i;
                ns += 1;
            } else {
                large[nl] = i;
                nl += 1;
            }
        }

        while (ns > 0 and nl > 0) {
            ns -= 1;
            const s = small[ns];
            nl -= 1;
            const l = large[nl];

            tbl.entries[s] = .{
                .thresh = @intCast(work[s]),
                .alias_sym = @intCast(l),
                .alias_base = 0,
                .pad = 0,
            };

            work[l] = (work[l] + work[s]) - BUCKET_CAP;
            if (work[l] < BUCKET_CAP) {
                small[ns] = l;
                ns += 1;
            } else {
                large[nl] = l;
                nl += 1;
            }
        }

        while (nl > 0) {
            nl -= 1;
            const l = large[nl];
            tbl.entries[l] = .{
                .thresh = @intCast(BUCKET_CAP),
                .alias_sym = @intCast(l),
                .alias_base = 0,
                .pad = 0,
            };
        }

        while (ns > 0) {
            ns -= 1;
            const s = small[ns];
            tbl.entries[s] = .{
                .thresh = @intCast(BUCKET_CAP),
                .alias_sym = @intCast(s),
                .alias_base = 0,
                .pad = 0,
            };
        }

        // Assign contiguous alias_base ranks inside each donor symbol's frequency interval
        var next_rank: [ALPHABET]u32 = undefined;
        for (0..ALPHABET) |i| {
            next_rank[i] = tbl.entries[i].thresh;
        }
        for (0..ALPHABET) |b| {
            const th = tbl.entries[b].thresh;
            if (th < BUCKET_CAP) {
                const a: usize = tbl.entries[b].alias_sym;
                tbl.entries[b].alias_base = @intCast(next_rank[a]);
                next_rank[a] += (BUCKET_CAP - th);
            }
        }

        // Populate encode_slot map so encoder & Walker alias decoder agree 100%
        for (0..ALPHABET) |b| {
            const th: u32 = tbl.entries[b].thresh;
            for (0..th) |k| {
                const slot: u16 = @intCast(b * BUCKET_CAP + k);
                tbl.encode_slot[tbl.cum[b] + @as(u32, @intCast(k))] = slot;
            }
            const a: usize = tbl.entries[b].alias_sym;
            const abase: u32 = tbl.entries[b].alias_base;
            for (th..BUCKET_CAP) |k| {
                const slot: u16 = @intCast(b * BUCKET_CAP + k);
                const r: u32 = abase + (@as(u32, @intCast(k)) - th);
                tbl.encode_slot[tbl.cum[a] + r] = slot;
            }
        }

        return tbl;
    }
};
