const std = @import("std");
const pnl = @import("panel.zig");
const ld = @import("ld_em.zig");

var heap_buf: [1024 * 1024]u8 = undefined;

fn hashU32(h: *std.hash.XxHash64, v: u32) void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .little);
    h.update(&b);
}

fn hashF64Quant(h: *std.hash.XxHash64, v: f64, scale: f64) void {
    const q: i64 = @intFromFloat(v * scale + (if (v >= 0.0) @as(f64, 0.5) else @as(f64, -0.5)));
    var b: [8]u8 = undefined;
    std.mem.writeInt(i64, &b, q, .little);
    h.update(&b);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var hasher = std.hash.XxHash64.init(0x4C444D4154524958);

    const N = pnl.NUM_SNPS;
    const r2_mat = alloc.alloc(f64, N * N) catch return 1;
    const dp_mat = alloc.alloc(f64, N * N) catch return 2;

    // Evaluate two population cohorts: low-recombination (strong LD) and higher-recombination
    const seeds = [_]u64{ 0x504F50315F4C4401, 0x504F50325F4C4402 };
    const recomb_rates = [_]u64{ 25, 110 };

    for (0..2) |cohort| {
        const panel = pnl.GenotypePanel.init(alloc, seeds[cohort], recomb_rates[cohort]) catch return 3;
        @memset(r2_mat, 0.0);
        @memset(dp_mat, 0.0);

        for (0..N) |s| {
            r2_mat[s * N + s] = 1.0;
            dp_mat[s * N + s] = 1.0;
            hashF64Quant(&hasher, panel.maf[s], 100000.0);
            hashF64Quant(&hasher, panel.het_obs[s], 100000.0);
        }

        var strong_ld_pairs: u32 = 0;
        var sum_r2_adj: f64 = 0.0;

        for (0..N) |i| {
            const ga = panel.genotypes[i * pnl.NUM_IND .. (i + 1) * pnl.NUM_IND];
            for (i + 1..N) |j| {
                const gb = panel.genotypes[j * pnl.NUM_IND .. (j + 1) * pnl.NUM_IND];
                const res = ld.computePairwiseLD(ga, gb);

                // Validate probability simplex and LD bounds
                const hap_sum = res.hap_AB + res.hap_Ab + res.hap_aB + res.hap_ab;
                if (@abs(hap_sum - 1.0) > 1e-9) return 100;
                if (res.r2 < -1e-12 or res.r2 > 1.0 + 1e-9) return 101;
                if (res.d_prime < -1e-12 or res.d_prime > 1.0 + 1e-9) return 102;
                if (res.r2 > res.d_prime + 1e-6) return 103;

                r2_mat[i * N + j] = res.r2;
                r2_mat[j * N + i] = res.r2;
                dp_mat[i * N + j] = res.d_prime;
                dp_mat[j * N + i] = res.d_prime;

                if (res.r2 >= 0.5) strong_ld_pairs += 1;
                if (j == i + 1) sum_r2_adj += res.r2;

                hashF64Quant(&hasher, res.r2, 1000000.0);
                hashF64Quant(&hasher, res.d_prime, 1000000.0);
                hashU32(&hasher, res.em_iters);
            }
        }

        const blocks = ld.detectLDBlocks(alloc, r2_mat, dp_mat, N) catch return 4;
        hashU32(&hasher, strong_ld_pairs);
        hashF64Quant(&hasher, sum_r2_adj, 100000.0);
        hashU32(&hasher, @intCast(blocks.len));
        for (blocks) |b| {
            hashU32(&hasher, b.start_snp);
            hashU32(&hasher, b.end_snp);
            hashF64Quant(&hasher, b.mean_r2, 100000.0);
        }

        alloc.free(blocks);
        alloc.free(panel.genotypes);
    }

    alloc.free(r2_mat);
    alloc.free(dp_mat);

    return hasher.final();
}
