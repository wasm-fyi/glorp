const std = @import("std");

pub const NUM_SNPS: usize = 64;
pub const NUM_IND: usize = 256;
pub const MISSING: u8 = 255;

pub const GenotypePanel = struct {
    // genotypes[snp * NUM_IND + ind] in {0, 1, 2, MISSING}
    genotypes: []u8,
    maf: [NUM_SNPS]f64,
    het_obs: [NUM_SNPS]f64,

    pub fn init(alloc: std.mem.Allocator, seed: u64, recomb_rate: u64) !GenotypePanel {
        const geno = try alloc.alloc(u8, NUM_SNPS * NUM_IND);
        var prng = std.Random.SplitMix64.init(seed);

        // Generate 8 founder haplotypes per LD block (4 blocks of 16 SNPs each)
        var founders: [4][8][16]u8 = undefined;
        for (0..4) |blk| {
            for (0..8) |h| {
                for (0..16) |s| {
                    // Correlated alleles within block founders
                    founders[blk][h][s] = if ((prng.next() % 100) < (30 + (h * 7) % 45)) 1 else 0;
                }
            }
        }

        // Sample 2 * NUM_IND haploid chromosomes with occasional recombination & mutation, then pair into diploids
        var hap_a: [NUM_SNPS]u8 = undefined;
        var hap_b: [NUM_SNPS]u8 = undefined;

        for (0..NUM_IND) |ind| {
            for (0..2) |chr| {
                const dst = if (chr == 0) &hap_a else &hap_b;
                var cur_f: usize = @intCast(prng.next() & 7);
                for (0..NUM_SNPS) |snp| {
                    const blk = snp / 16;
                    const off = snp % 16;
                    if (off == 0 or (prng.next() % 1000) < recomb_rate) {
                        cur_f = @intCast(prng.next() & 7);
                    }
                    var allele = founders[blk][cur_f][off];
                    if ((prng.next() % 1000) < 25) {
                        allele ^= 1; // rare SNP mutation / gene conversion
                    }
                    dst[snp] = allele;
                }
            }

            for (0..NUM_SNPS) |snp| {
                const val: u8 = if ((prng.next() % 1000) < 18)
                    MISSING
                else
                    hap_a[snp] + hap_b[snp];
                geno[snp * NUM_IND + ind] = val;
            }
        }

        var panel = GenotypePanel{
            .genotypes = geno,
            .maf = undefined,
            .het_obs = undefined,
        };
        panel.computeAlleleStats();
        return panel;
    }

    fn computeAlleleStats(self: *GenotypePanel) void {
        for (0..NUM_SNPS) |s| {
            var n_valid: u32 = 0;
            var alt_cnt: u32 = 0;
            var het_cnt: u32 = 0;
            const row = self.genotypes[s * NUM_IND .. (s + 1) * NUM_IND];
            for (row) |g| {
                if (g == MISSING) continue;
                n_valid += 1;
                alt_cnt += g;
                if (g == 1) het_cnt += 1;
            }
            if (n_valid > 0) {
                const p = @as(f64, @floatFromInt(alt_cnt)) / @as(f64, @floatFromInt(2 * n_valid));
                self.maf[s] = @min(p, 1.0 - p);
                self.het_obs[s] = @as(f64, @floatFromInt(het_cnt)) / @as(f64, @floatFromInt(n_valid));
            } else {
                self.maf[s] = 0.0;
                self.het_obs[s] = 0.0;
            }
        }
    }
};
