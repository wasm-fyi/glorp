const syncmer = @import("syncmer.zig");

const BASES = [4]u8{ 'A', 'C', 'G', 'T' };

fn splitmix(state: *u64) u64 {
    state.* +%= 0x9E3779B97F4A7C15;
    return syncmer.mix64(state.* -% 0x9E3779B97F4A7C15);
}

pub fn generateGenome(buf: []u8, seed: u64) void {
    var rng = seed;
    for (buf, 0..) |*slot, i| {
        const r = splitmix(&rng);
        // Mild GC wave across genome
        if (((i >> 9) & 1) == 0) {
            slot.* = BASES[@intCast(r & 3)];
        } else {
            const p = r & 7;
            slot.* = if (p < 2) 'A' else if (p < 4) 'C' else if (p < 6) 'G' else 'T';
        }
    }
}

pub fn sampleMutatedRead(genome: []const u8, out_read: []u8, read_idx: usize, seed: u64) void {
    var rng = seed ^ (@as(u64, read_idx) *% 0xBF58476D1CE4E5B9);
    const rev_strand = (read_idx & 1) == 1;
    const max_start = genome.len - out_read.len - 16;
    const start = @as(usize, @intCast(splitmix(&rng) % max_start));

    var gi: usize = 0;
    var ri: usize = 0;
    while (ri < out_read.len and start + gi < genome.len) {
        const r = splitmix(&rng);
        const mod = r % 250;
        if (mod == 0 and ri + 1 < out_read.len) {
            // 0.4% insertion error
            out_read[ri] = BASES[@intCast((r >> 8) & 3)];
            ri += 1;
            continue;
        } else if (mod == 1) {
            // 0.4% deletion error
            gi += 1;
            continue;
        }

        var b = genome[start + gi];
        if (mod >= 2 and mod < 8) {
            // ~2.4% substitution error
            b = BASES[@intCast((r >> 12) & 3)];
        }
        out_read[ri] = b;
        gi += 1;
        ri += 1;
    }

    if (rev_strand) {
        var l: usize = 0;
        var r_idx: usize = out_read.len - 1;
        while (l < r_idx) {
            const bl = complement(out_read[l]);
            const br = complement(out_read[r_idx]);
            out_read[l] = br;
            out_read[r_idx] = bl;
            l += 1;
            r_idx -= 1;
        }
        if (l == r_idx) {
            out_read[l] = complement(out_read[l]);
        }
    }
}

inline fn complement(b: u8) u8 {
    return switch (b) {
        'A' => 'T',
        'C' => 'G',
        'G' => 'C',
        'T' => 'A',
        else => 'N',
    };
}
