//! Deterministic diploid PacBio HiFi read simulator with maternal/paternal
//! heterozygous SNP bubble loci, homozygous shared flanks, and forward/reverse
//! strand sampling. Bases encoded as 0=A, 1=C, 2=G, 3=T (complement = b ^ 3).

const std = @import("std");

pub const Rng64 = struct {
    state: u64,

    pub fn init(seed: u64) Rng64 {
        return .{ .state = seed };
    }

    pub fn next(self: *Rng64) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn bounded(self: *Rng64, bound: usize) usize {
        return @intCast(self.next() % @as(u64, @intCast(bound)));
    }
};

pub const Read = struct {
    id: u32,
    offset: u32, // offset in flat seq_pool
    len: u16,
    true_hap: u8, // 0 = maternal, 1 = paternal (metadata for phasing validation)
    is_spur: bool,
    true_pos: u32,
    mean_qv: f32,
};

pub const ReadSet = struct {
    reads: []Read,
    seq_pool: []u8, // forward bases (0..3)
    rc_pool: []u8, // reverse-complement bases (0..3)
    qual_pool: []i8, // signed Phred quality offsets (exercises sign-ext!)
    hap0_len: usize,
    hap1_len: usize,

    pub inline fn getOriented(self: *const ReadSet, read_id: u32, is_rev: bool) []const u8 {
        const r = self.reads[read_id];
        const s: usize = r.offset;
        const e: usize = s + r.len;
        return if (is_rev) self.rc_pool[s..e] else self.seq_pool[s..e];
    }

    pub inline fn getQual(self: *const ReadSet, read_id: u32) []const i8 {
        const r = self.reads[read_id];
        const s: usize = r.offset;
        return self.qual_pool[s .. s + r.len];
    }
};

pub inline fn revCompBase(b: u8) u8 {
    return b ^ 3;
}

/// Synthesize a 6,400 bp diploid chromosome pair with 6 distinct heterozygous
/// bubble islands separated by homozygous shared stretches, then sample 112
/// high-accuracy PacBio HiFi reads (420..580 bp, both strands) plus 4 short
/// erroneous tip-spur reads.
pub fn generateDiploidHiFiReads(alloc: std.mem.Allocator) !ReadSet {
    var rng = Rng64.init(0x41F1_A5E3_D191_01D5);

    const genome_len: usize = 6400;
    const hap0 = try alloc.alloc(u8, genome_len);
    const hap1 = try alloc.alloc(u8, genome_len);

    // 1. Construct maternal haplotype with biologically realistic local GC variation
    for (0..genome_len) |i| {
        const blk = (i / 320) & 3;
        const r = rng.bounded(100);
        hap0[i] = switch (blk) {
            0 => if (r < 20) 0 else if (r < 50) 1 else if (r < 80) 2 else 3,
            1 => if (r < 30) 0 else if (r < 50) 1 else if (r < 70) 2 else 3,
            else => @intCast(r & 3),
        };
    }

    // Copy maternal into paternal, then introduce 6 phased heterozygous bubble loci
    // spaced ~920 bp apart (wider than read length so homozygous bridges separate bubbles!)
    @memcpy(hap1, hap0);

    const bubble_centers = [_]usize{ 820, 1740, 2660, 3580, 4500, 5420 };
    for (bubble_centers) |center| {
        // Plant 5 phased heterozygous SNPs across a 160 bp bubble span
        const offsets = [_]usize{ 0, 32, 74, 112, 152 };
        for (offsets) |off| {
            const p = center + off;
            if (p < genome_len) {
                hap1[p] = (hap0[p] + 1 + @as(u8, @intCast(rng.bounded(3)))) & 3;
            }
        }
    }

    // 2. Sample staggered PacBio HiFi reads across both haplotypes (~9x per hap)
    // Deterministic staggered grid + jitter guarantees full tiling with rich transitive overlaps
    const reads_per_hap: usize = 54;
    const num_spurs: usize = 4;
    const total_reads: usize = reads_per_hap * 2 + num_spurs;

    var reads = try alloc.alloc(Read, total_reads);
    const max_pool = total_reads * 640;
    var seq_pool = try alloc.alloc(u8, max_pool);
    var rc_pool = try alloc.alloc(u8, max_pool);
    var qual_pool = try alloc.alloc(i8, max_pool);

    var pool_cursor: usize = 0;
    var rid: u32 = 0;

    for (0..2) |hap_idx| {
        const src_hap = if (hap_idx == 0) hap0 else hap1;
        for (0..reads_per_hap) |k| {
            const base_pos = (k * (genome_len - 560)) / (reads_per_hap - 1);
            const jitter = rng.bounded(28);
            const start = @min(base_pos + jitter, genome_len - 460);
            const rlen: usize = 450 + rng.bounded(110);
            const actual_len = @min(rlen, genome_len - start);
            const flip_strand = (rng.next() & 1) == 1;

            const dst_fwd = seq_pool[pool_cursor .. pool_cursor + actual_len];
            const dst_rc = rc_pool[pool_cursor .. pool_cursor + actual_len];
            const dst_q = qual_pool[pool_cursor .. pool_cursor + actual_len];

            if (!flip_strand) {
                @memcpy(dst_fwd, src_hap[start .. start + actual_len]);
            } else {
                for (0..actual_len) |i| {
                    dst_fwd[i] = revCompBase(src_hap[start + actual_len - 1 - i]);
                }
            }

            // Very rare HiFi base substitution error (~0.04%, mostly near ends) on ~15% of reads
            if ((k % 7) == 3 and actual_len > 60) {
                const epos = 24 + rng.bounded(actual_len - 48);
                dst_fwd[epos] = (dst_fwd[epos] + 1) & 3;
            }

            // Build exact reverse-complement pool
            for (0..actual_len) |i| {
                dst_rc[i] = revCompBase(dst_fwd[actual_len - 1 - i]);
            }

            // Generate signed Phred quality deltas (-12..+20 around Q30 baseline)
            var qsum: f32 = 0.0;
            for (0..actual_len) |i| {
                const edge_dist = @min(i, actual_len - 1 - i);
                const raw: i8 = if (edge_dist < 20)
                    @as(i8, -8) + @as(i8, @intCast(rng.bounded(12)))
                else
                    @as(i8, 4) + @as(i8, @intCast(rng.bounded(16)));
                dst_q[i] = raw;
                qsum += 30.0 + @as(f32, @floatFromInt(raw));
            }

            reads[rid] = .{
                .id = rid,
                .offset = @intCast(pool_cursor),
                .len = @intCast(actual_len),
                .true_hap = @intCast(hap_idx),
                .is_spur = false,
                .true_pos = @intCast(start),
                .mean_qv = qsum / @as(f32, @floatFromInt(actual_len)),
            };
            pool_cursor += actual_len;
            rid += 1;
        }
    }

    // 3. Inject 4 realistic chimeric / error-tail spur reads (prefix matches genome,
    //    suffix diverges -> creates dead-end tips that Myers + tip-trimming must prune!)
    const spur_starts = [_]usize{ 1100, 2200, 3900, 5050 };
    for (spur_starts, 0..) |spos, si| {
        const slen: usize = 440;
        const dst_fwd = seq_pool[pool_cursor .. pool_cursor + slen];
        const dst_rc = rc_pool[pool_cursor .. pool_cursor + slen];
        const dst_q = qual_pool[pool_cursor .. pool_cursor + slen];

        // First 260 bp match hap0 exactly; trailing 180 bp are divergent error tail
        @memcpy(dst_fwd[0..260], hap0[spos .. spos + 260]);
        for (260..slen) |i| {
            dst_fwd[i] = @intCast(rng.bounded(4));
        }
        for (0..slen) |i| {
            dst_rc[i] = revCompBase(dst_fwd[slen - 1 - i]);
            dst_q[i] = if (i < 260) 6 else -10;
        }
        reads[rid] = .{
            .id = rid,
            .offset = @intCast(pool_cursor),
            .len = @intCast(slen),
            .true_hap = @intCast(si & 1),
            .is_spur = true,
            .true_pos = @intCast(spos),
            .mean_qv = 24.5,
        };
        pool_cursor += slen;
        rid += 1;
    }

    return .{
        .reads = reads,
        .seq_pool = seq_pool[0..pool_cursor],
        .rc_pool = rc_pool[0..pool_cursor],
        .qual_pool = qual_pool[0..pool_cursor],
        .hap0_len = genome_len,
        .hap1_len = genome_len,
    };
}
