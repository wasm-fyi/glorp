//! Sparse Symmetric CSR Hi-C Contact Matrix Builder in Memory64
const std = @import("std");

pub const SymmetricCsr = struct {
    n_bins: usize,
    row_ptr: []usize,
    col_idx: []u32,
    raw_vals: []f64,
    bal_vals: []f64,
    bin_bias_true: []f64,
    compartment_true: []i8,
    tad_starts: []u32,
};

pub fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randUniform(state: *u64) f64 {
    const u = splitmix64(state) >> 11;
    return @as(f64, @floatFromInt(u)) * (1.0 / 9007199254740992.0);
}

/// Synthesize a realistic intra-chromosomal Hi-C contact matrix in symmetric CSR:
/// - Power-law polymer distance decay P(s) ~ (1 + s)^(-1.05)
/// - Multi-scale TAD blocks with sharp CTCF corner loops
/// - A/B compartment plaid modulation
/// - Multiplicative GC/mappability bias per bin + unmappable gap bins
pub fn buildSyntheticHiCMatrix(
    alloc: std.mem.Allocator,
    chrom_idx: usize,
    n_bins: usize,
    max_diag: usize,
    rng: *u64,
) !SymmetricCsr {
    const row_ptr = try alloc.alloc(usize, n_bins + 1);
    const bin_bias = try alloc.alloc(f64, n_bins);
    const comp_true = try alloc.alloc(i8, n_bins);
    const tad_id = try alloc.alloc(u32, n_bins);

    // Assign hierarchical TAD intervals across the chromosome
    var tad_list: [128]u32 = undefined;
    var n_tads: usize = 0;
    var pos: usize = 0;
    while (pos < n_bins) {
        if (n_tads < tad_list.len) {
            tad_list[n_tads] = @intCast(pos);
            n_tads += 1;
        }
        const span = 22 + @as(usize, @intCast(splitmix64(rng) % 28));
        const end = @min(n_bins, pos + span);
        for (pos..end) |b| {
            tad_id[b] = @intCast(n_tads - 1);
        }
        pos = end;
    }
    const tad_starts = try alloc.alloc(u32, n_tads);
    @memcpy(tad_starts, tad_list[0..n_tads]);

    // Assign A/B compartment blocks (~100-180 bins) & multiplicative biases
    var comp_cur: i8 = if ((chrom_idx & 1) == 0) 1 else -1;
    var comp_rem: usize = 95;
    for (0..n_bins) |b| {
        if (comp_rem == 0) {
            comp_cur = -comp_cur;
            comp_rem = 80 + @as(usize, @intCast(splitmix64(rng) % 90));
        }
        comp_rem -= 1;
        comp_true[b] = comp_cur;

        // Unmappable centromeric/repeat gaps (~2.5%)
        if (b >= n_bins / 2 - 4 and b <= n_bins / 2 + 4) {
            bin_bias[b] = 0.0;
        } else if ((splitmix64(rng) % 47) == 0) {
            bin_bias[b] = 0.0;
        } else {
            // Multiplicative bias in [0.55, 1.85]
            bin_bias[b] = 0.55 + 1.30 * randUniform(rng);
        }
    }

    // Two-pass symmetric CSR construction (exact symmetric storage for fast SpMV & KR)
    var total_nnz: usize = 0;
    for (0..n_bins) |i| {
        row_ptr[i] = total_nnz;
        if (bin_bias[i] == 0.0) continue;
        const j_lo = if (i > max_diag) i - max_diag else 0;
        const j_hi = @min(n_bins - 1, i + max_diag);
        for (j_lo..j_hi + 1) |j| {
            if (bin_bias[j] == 0.0) continue;
            const d = if (i >= j) i - j else j - i;
            // Include dense near-diagonal band and sparser long-range compartment/loop contacts
            if (d <= 64 or ((i *% 17 +% j *% 31 +% chrom_idx) % 3 == 0)) {
                total_nnz += 1;
            }
        }
    }
    row_ptr[n_bins] = total_nnz;

    const col_idx = try alloc.alloc(u32, total_nnz);
    const raw_vals = try alloc.alloc(f64, total_nnz);
    const bal_vals = try alloc.alloc(f64, total_nnz);

    var write_pos: usize = 0;
    for (0..n_bins) |i| {
        if (bin_bias[i] == 0.0) continue;
        const j_lo = if (i > max_diag) i - max_diag else 0;
        const j_hi = @min(n_bins - 1, i + max_diag);
        for (j_lo..j_hi + 1) |j| {
            if (bin_bias[j] == 0.0) continue;
            const d = if (i >= j) i - j else j - i;
            if (d > 64 and ((i *% 17 +% j *% 31 +% chrom_idx) % 3 != 0)) continue;

            // Deterministic symmetric contact intensity A_ij = A_ji
            const a = @min(i, j);
            const b = @max(i, j);
            var h = @as(u64, @intCast(chrom_idx)) *% 0x9e3779b97f4a7c15;
            h ^= @as(u64, @intCast(a)) *% 0xbf58476d1ce4e5b9;
            h ^= @as(u64, @intCast(b)) *% 0x94d049bb133111eb;
            h = (h ^ (h >> 30)) *% 0xbf58476d1ce4e5b9;
            const jitter = 0.88 + 0.24 * @as(f64, @floatFromInt(h & 0xffff)) / 65535.0;

            const dist_decay = 120.0 / std.math.pow(f64, 1.0 + @as(f64, @floatFromInt(d)), 1.04);
            const same_tad = tad_id[i] == tad_id[j];
            const tad_factor: f64 = if (same_tad) 2.85 else 0.42;

            // CTCF corner loop peak near TAD boundaries
            var loop_boost: f64 = 1.0;
            if (same_tad and d >= 14) {
                const ti = tad_id[i];
                const t_start = tad_starts[ti];
                const t_end = if (ti + 1 < n_tads) tad_starts[ti + 1] else @as(u32, @intCast(n_bins));
                if (a >= t_start and a <= t_start + 2 and b + 3 >= t_end and b < t_end) {
                    loop_boost = 4.2;
                }
            }

            const same_comp = comp_true[i] == comp_true[j];
            const comp_factor: f64 = if (d > 24) (if (same_comp) 1.38 else 0.72) else 1.0;

            const val = dist_decay * tad_factor * loop_boost * comp_factor * bin_bias[i] * bin_bias[j] * jitter;
            col_idx[write_pos] = @intCast(j);
            raw_vals[write_pos] = val;
            bal_vals[write_pos] = val;
            write_pos += 1;
        }
    }

    return .{
        .n_bins = n_bins,
        .row_ptr = row_ptr,
        .col_idx = col_idx,
        .raw_vals = raw_vals,
        .bal_vals = bal_vals,
        .bin_bias_true = bin_bias,
        .compartment_true = comp_true,
        .tad_starts = tad_starts,
    };
}
