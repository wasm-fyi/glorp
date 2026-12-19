const std = @import("std");
const pnl = @import("panel.zig");

pub const LDResult = struct {
    hap_AB: f64,
    hap_Ab: f64,
    hap_aB: f64,
    hap_ab: f64,
    d: f64,
    d_prime: f64,
    r2: f64,
    chi2: f64,
    em_iters: u16,
    valid_n: u16,
};

pub const LDBlock = struct {
    start_snp: u16,
    end_snp: u16,
    mean_r2: f64,
};

pub fn computePairwiseLD(
    geno_a: []const u8,
    geno_b: []const u8,
) LDResult {
    // 3x3 genotype contingency table for (0=AA, 1=Aa, 2=aa) x (0=BB, 1=Bb, 2=bb)
    var c = [3][3]u32{
        .{ 0, 0, 0 },
        .{ 0, 0, 0 },
        .{ 0, 0, 0 },
    };
    var n_valid: u32 = 0;

    for (0..pnl.NUM_IND) |k| {
        const ga = geno_a[k];
        const gb = geno_b[k];
        if (ga > 2 or gb > 2) continue;
        c[ga][gb] += 1;
        n_valid += 1;
    }

    if (n_valid == 0) {
        return .{
            .hap_AB = 0.25,
            .hap_Ab = 0.25,
            .hap_aB = 0.25,
            .hap_ab = 0.25,
            .d = 0,
            .d_prime = 0,
            .r2 = 0,
            .chi2 = 0,
            .em_iters = 0,
            .valid_n = 0,
        };
    }

    const total_hap = @as(f64, @floatFromInt(2 * n_valid));

    // Unambiguous haplotype counts from 8 non-double-het cells
    const u_AB = @as(f64, @floatFromInt(2 * c[0][0] + c[0][1] + c[1][0]));
    const u_Ab = @as(f64, @floatFromInt(2 * c[0][2] + c[0][1] + c[1][2]));
    const u_aB = @as(f64, @floatFromInt(2 * c[2][0] + c[2][1] + c[1][0]));
    const u_ab = @as(f64, @floatFromInt(2 * c[2][2] + c[2][1] + c[1][2]));
    const n_het = @as(f64, @floatFromInt(c[1][1]));

    const p_A_init = (u_AB + u_Ab + n_het) / total_hap;
    const q_B_init = (u_AB + u_aB + n_het) / total_hap;

    var h_AB = p_A_init * q_B_init;
    var h_Ab = p_A_init * (1.0 - q_B_init);
    var h_aB = (1.0 - p_A_init) * q_B_init;
    var h_ab = (1.0 - p_A_init) * (1.0 - q_B_init);

    var iters: u16 = 0;
    if (c[1][1] == 0) {
        h_AB = u_AB / total_hap;
        h_Ab = u_Ab / total_hap;
        h_aB = u_aB / total_hap;
        h_ab = u_ab / total_hap;
        iters = 1;
    } else {
        while (iters < 80) : (iters += 1) {
            const cis = h_AB * h_ab;
            const trans = h_Ab * h_aB;
            const denom = cis + trans;
            const w_cis = if (denom > 1e-18) cis / denom else 0.5;
            const n_cis = n_het * w_cis;
            const n_trans = n_het - n_cis;

            const nh_AB = (u_AB + n_cis) / total_hap;
            const nh_ab = (u_ab + n_cis) / total_hap;
            const nh_Ab = (u_Ab + n_trans) / total_hap;
            const nh_aB = (u_aB + n_trans) / total_hap;

            const diff = @max(
                @max(@abs(nh_AB - h_AB), @abs(nh_ab - h_ab)),
                @max(@abs(nh_Ab - h_Ab), @abs(nh_aB - h_aB)),
            );
            h_AB = nh_AB;
            h_ab = nh_ab;
            h_Ab = nh_Ab;
            h_aB = nh_aB;

            if (diff < 1e-12) {
                iters += 1;
                break;
            }
        }
    }

    const p_A = h_AB + h_Ab;
    const q_B = h_AB + h_aB;
    const d = h_AB - p_A * q_B;
    const d_max = if (d >= 0.0)
        @min(p_A * (1.0 - q_B), (1.0 - p_A) * q_B)
    else
        @min(p_A * q_B, (1.0 - p_A) * (1.0 - q_B));

    var d_prime = if (d_max > 1e-15) @abs(d) / d_max else 0.0;
    if (d_prime > 1.0) d_prime = 1.0;

    const var_ab = p_A * (1.0 - p_A) * q_B * (1.0 - q_B);
    var r2 = if (var_ab > 1e-15) (d * d) / var_ab else 0.0;
    if (r2 > 1.0) r2 = 1.0;

    const chi2 = total_hap * r2;

    return .{
        .hap_AB = h_AB,
        .hap_Ab = h_Ab,
        .hap_aB = h_aB,
        .hap_ab = h_ab,
        .d = d,
        .d_prime = d_prime,
        .r2 = r2,
        .chi2 = chi2,
        .em_iters = iters,
        .valid_n = @intCast(n_valid),
    };
}

pub fn detectLDBlocks(
    alloc: std.mem.Allocator,
    r2_mat: []const f64,
    dp_mat: []const f64,
    n_snps: usize,
) ![]LDBlock {
    var blocks: std.ArrayListUnmanaged(LDBlock) = .empty;
    var i: usize = 0;
    while (i + 1 < n_snps) {
        var j = i + 1;
        var sum_r2: f64 = 0.0;
        var pair_cnt: usize = 0;
        while (j < n_snps) : (j += 1) {
            var all_strong = true;
            for (i..j) |k| {
                const idx = k * n_snps + j;
                if (dp_mat[idx] < 0.72 and r2_mat[idx] < 0.35) {
                    all_strong = false;
                    break;
                }
            }
            if (!all_strong) break;
            for (i..j) |k| {
                sum_r2 += r2_mat[k * n_snps + j];
                pair_cnt += 1;
            }
        }
        const end_snp = j - 1;
        if (end_snp > i and pair_cnt > 0) {
            try blocks.append(alloc, .{
                .start_snp = @intCast(i),
                .end_snp = @intCast(end_snp),
                .mean_r2 = sum_r2 / @as(f64, @floatFromInt(pair_cnt)),
            });
            i = end_snp + 1;
        } else {
            i += 1;
        }
    }
    return try blocks.toOwnedSlice(alloc);
}
