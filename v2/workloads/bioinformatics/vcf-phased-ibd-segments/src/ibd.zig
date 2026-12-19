const std = @import("std");

pub const NUM_SNPS: usize = 4096;
pub const NUM_WORDS: usize = NUM_SNPS / 64;
pub const NUM_SAMPLES: usize = 12;
pub const NUM_HAPS: usize = NUM_SAMPLES * 2;

pub const IbdSegment = struct {
    hap_a: u16,
    hap_b: u16,
    start_snp: u32,
    end_snp: u32,
    cm_len_q16: u32,
    switch_count: u16,
    discord_count: u16,
};

pub const PlantedTract = struct {
    hap_a: u16,
    hap_b: u16,
    start_snp: u32,
    end_snp: u32,
    has_switch: bool,
    switch_snp: u32,
};

pub const Cohort = struct {
    // Byte-per-allele representation for fast SIMD vector scans + bit-packed words
    haps: [NUM_HAPS][NUM_SNPS]u8,
    words: [NUM_HAPS][NUM_WORDS]u64,
    cm_map: [NUM_SNPS]f32,
    bp_pos: [NUM_SNPS]u32,
    planted: [16]PlantedTract,
    n_planted: usize,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn buildGeneticMap(cohort: *Cohort, rng: *u64) void {
    var cm: f32 = 0.0;
    var bp: u32 = 10000;
    for (0..NUM_SNPS) |i| {
        cohort.cm_map[i] = cm;
        cohort.bp_pos[i] = bp;
        // Simulate recombination hotspots every ~256 SNPs
        const hotspot: f32 = if ((i & 255) >= 120 and (i & 255) <= 140) 0.075 else 0.025;
        const jitter: f32 = @as(f32, @floatFromInt(splitmix64(rng) & 15)) * 0.001;
        cm += hotspot + jitter;
        bp += 18000 + @as(u32, @intCast(splitmix64(rng) & 4095));
    }
}

pub fn repackWords(cohort: *Cohort) void {
    for (0..NUM_HAPS) |h| {
        for (0..NUM_WORDS) |w| {
            var acc: u64 = 0;
            const base = w * 64;
            for (0..64) |b| {
                if (cohort.haps[h][base + b] != 0) {
                    acc |= (@as(u64, 1) << @intCast(b));
                }
            }
            cohort.words[h][w] = acc;
        }
    }
}

pub fn synthesizeCohort(cohort: *Cohort, rng: *u64) void {
    buildGeneticMap(cohort, rng);

    // Background minor allele frequencies (MAF 0.12..0.48) with short-range LD
    var maf: [NUM_SNPS]u8 = undefined;
    for (0..NUM_SNPS) |i| {
        maf[i] = @intCast(12 + (splitmix64(rng) % 37));
    }

    for (0..NUM_HAPS) |h| {
        var prev: u8 = 0;
        for (0..NUM_SNPS) |i| {
            const roll = splitmix64(rng) % 100;
            // Weak local LD correlation with previous allele
            const threshold: u64 = if ((i & 7) != 0 and prev == 1) maf[i] + 10 else maf[i];
            const allele: u8 = if (roll < threshold) 1 else 0;
            cohort.haps[h][i] = allele;
            prev = allele;
        }
    }

    // Plant 12 IBD tracts across distinct sample pairs, 4 with phase-switch errors
    const specs = [_]struct { ha: u16, hb: u16, s: u32, e: u32, sw: bool }{
        .{ .ha = 0, .hb = 2, .s = 120, .e = 560, .sw = false },
        .{ .ha = 1, .hb = 4, .s = 400, .e = 980, .sw = true },
        .{ .ha = 3, .hb = 6, .s = 820, .e = 1350, .sw = false },
        .{ .ha = 5, .hb = 8, .s = 1100, .e = 1720, .sw = true },
        .{ .ha = 7, .hb = 10, .s = 1500, .e = 2050, .sw = false },
        .{ .ha = 9, .hb = 12, .s = 1900, .e = 2480, .sw = false },
        .{ .ha = 11, .hb = 14, .s = 2200, .e = 2850, .sw = true },
        .{ .ha = 13, .hb = 16, .s = 2600, .e = 3150, .sw = false },
        .{ .ha = 15, .hb = 18, .s = 2950, .e = 3520, .sw = true },
        .{ .ha = 17, .hb = 20, .s = 3250, .e = 3820, .sw = false },
        .{ .ha = 19, .hb = 22, .s = 200, .e = 740, .sw = false },
        .{ .ha = 21, .hb = 23, .s = 3400, .e = 3980, .sw = false },
    };

    cohort.n_planted = specs.len;
    for (specs, 0..) |sp, idx| {
        const sw_snp: u32 = if (sp.sw) (sp.s + sp.e) / 2 else 0;
        cohort.planted[idx] = .{
            .hap_a = sp.ha,
            .hap_b = sp.hb,
            .start_snp = sp.s,
            .end_snp = sp.e,
            .has_switch = sp.sw,
            .switch_snp = sw_snp,
        };

        var cur_hb: usize = sp.hb;
        for (sp.s..sp.e) |snp| {
            if (sp.sw and snp == sw_snp) {
                // Simulate phasing switch error on sample B at midpoint
                cur_hb = sp.hb ^ 1;
            }
            var allele = cohort.haps[sp.ha][snp];
            // Inject ~0.2% genotyping error
            if ((splitmix64(rng) % 500) == 0) {
                allele ^= 1;
            }
            cohort.haps[cur_hb][snp] = allele;
        }
    }

    repackWords(cohort);
}

// SIMD128 16-SNP block equality check: returns bitmask of mismatching positions in [base..base+15]
inline fn simdMismatchMask16(a: [*]const u8, b: [*]const u8) u16 {
    const va: @Vector(16, u8) = a[0..16].*;
    const vb: @Vector(16, u8) = b[0..16].*;
    const diff = va ^ vb;
    var mask: u16 = 0;
    inline for (0..16) |k| {
        if (diff[k] != 0) {
            mask |= (@as(u16, 1) << k);
        }
    }
    return mask;
}

fn confirmSwitchRun(
    cohort: *const Cohort,
    ha: usize,
    hb_switched: usize,
    start_snp: usize,
    min_snps: usize,
) bool {
    if (start_snp + min_snps >= NUM_SNPS) return false;
    var mismatches: usize = 0;
    for (start_snp..(start_snp + min_snps)) |i| {
        if (cohort.haps[ha][i] != cohort.haps[hb_switched][i]) {
            mismatches += 1;
            if (mismatches > 1) return false;
        }
    }
    return true;
}

pub fn detectIbdSegments(
    cohort: *const Cohort,
    allocator: std.mem.Allocator,
    min_seed_cm: f32,
    min_output_cm: f32,
    min_output_snps: u32,
) ![]IbdSegment {
    var segs = try std.ArrayList(IbdSegment).initCapacity(allocator, 64);

    // Track visited (sampleA, sampleB, startWord) coverage per pair to avoid duplicate re-extensions
    for (0..NUM_HAPS) |ha| {
        const samp_a = ha >> 1;
        for ((ha + 1)..NUM_HAPS) |hb| {
            const samp_b = hb >> 1;
            if (samp_a == samp_b) continue;

            var pos: usize = 0;
            while (pos + 32 < NUM_SNPS) {
                // Fast SIMD128 scan for exact/near-exact seed start
                var run_start = pos;
                var exact_len: usize = 0;
                while (pos + 16 <= NUM_SNPS) {
                    const mm = simdMismatchMask16(
                        @ptrCast(&cohort.haps[ha][pos]),
                        @ptrCast(&cohort.haps[hb][pos]),
                    );
                    if (mm == 0) {
                        if (exact_len == 0) run_start = pos;
                        exact_len += 16;
                        pos += 16;
                    } else {
                        const first_err: usize = @ctz(mm);
                        if (exact_len == 0) {
                            pos += first_err + 1;
                            run_start = pos;
                        } else {
                            exact_len += first_err;
                            pos += first_err;
                            break;
                        }
                    }
                }

                if (exact_len < 32) {
                    if (pos == run_start) pos += 1;
                    continue;
                }

                // Refine run_start backward across up to 15 exact bases
                while (run_start > 0 and cohort.haps[ha][run_start - 1] == cohort.haps[hb][run_start - 1]) {
                    run_start -= 1;
                }

                const seed_cm = cohort.cm_map[pos - 1] - cohort.cm_map[run_start];
                if (seed_cm < min_seed_cm) {
                    pos += 1;
                    continue;
                }

                // Extend forward with genotyping-error tolerance + phase-switch tolerance
                var cur_ha = ha;
                var cur_hb = hb;
                var end_snp = pos;
                var sw_cnt: u16 = 0;
                var disc_cnt: u16 = 0;
                var consecutive_err: usize = 0;

                var scan = pos;
                while (scan < NUM_SNPS) {
                    if (cohort.haps[cur_ha][scan] == cohort.haps[cur_hb][scan]) {
                        consecutive_err = 0;
                        end_snp = scan + 1;
                        scan += 1;
                    } else {
                        consecutive_err += 1;
                        if (consecutive_err == 1) {
                            // Look ahead: isolated genotyping error vs sustained break
                            var match_ahead: usize = 0;
                            const look_lim = @min(NUM_SNPS, scan + 12);
                            for ((scan + 1)..look_lim) |k| {
                                if (cohort.haps[cur_ha][k] == cohort.haps[cur_hb][k]) {
                                    match_ahead += 1;
                                }
                            }
                            if (match_ahead >= 9) {
                                disc_cnt += 1;
                                end_snp = scan + 1;
                                scan += 1;
                                continue;
                            }
                        }

                        // Probe phase-switch on sample B or sample A if within switch budget
                        if (sw_cnt < 3) {
                            const alt_hb = cur_hb ^ 1;
                            const alt_ha = cur_ha ^ 1;
                            if (confirmSwitchRun(cohort, cur_ha, alt_hb, scan + 1, 36)) {
                                cur_hb = alt_hb;
                                sw_cnt += 1;
                                consecutive_err = 0;
                                end_snp = scan + 1;
                                scan += 1;
                                continue;
                            } else if (confirmSwitchRun(cohort, alt_ha, cur_hb, scan + 1, 36)) {
                                cur_ha = alt_ha;
                                sw_cnt += 1;
                                consecutive_err = 0;
                                end_snp = scan + 1;
                                scan += 1;
                                continue;
                            }
                        }
                        break;
                    }
                }

                const total_snps: u32 = @intCast(end_snp - run_start);
                const total_cm = cohort.cm_map[end_snp - 1] - cohort.cm_map[run_start];
                if (total_cm >= min_output_cm and total_snps >= min_output_snps) {
                    const cm_q16: u32 = @intFromFloat(@round(total_cm * 65536.0));
                    try segs.append(allocator, .{
                        .hap_a = @intCast(ha),
                        .hap_b = @intCast(hb),
                        .start_snp = @intCast(run_start),
                        .end_snp = @intCast(end_snp),
                        .cm_len_q16 = cm_q16,
                        .switch_count = sw_cnt,
                        .discord_count = disc_cnt,
                    });
                }
                pos = end_snp + 1;
            }
        }
    }

    // Sort deterministically by (hap_a, hap_b, start_snp)
    const items = segs.items;
    std.sort.pdq(IbdSegment, items, {}, struct {
        fn lessThan(_: void, a: IbdSegment, b: IbdSegment) bool {
            if (a.hap_a != b.hap_a) return a.hap_a < b.hap_a;
            if (a.hap_b != b.hap_b) return a.hap_b < b.hap_b;
            return a.start_snp < b.start_snp;
        }
    }.lessThan);

    return segs.toOwnedSlice(allocator);
}
