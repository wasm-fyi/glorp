const std = @import("std");

pub const MAX_BARCODE_LEN: usize = 16;
pub const LANES: usize = 16;
pub const NUM_PANELS: usize = 4;
pub const READ_LEN: usize = 72;
pub const READS_PER_PANEL: usize = 96;

/// Base encoding: A=0, C=1, G=2, T=3, N=4
pub const BASE_N: u8 = 4;

pub const BarcodePanel = struct {
    barcode_len: u8,
    barcodes: [LANES][MAX_BARCODE_LEN]u8,
    /// Bit-parallel Peq tables: peq[base][word] has bit j of lane q set if barcode q[word*8 + j] == base
    peq0: [5]@Vector(16, u8),
    peq1: [5]@Vector(16, u8),
};

pub const ReadBatch = struct {
    reads: [READS_PER_PANEL][READ_LEN]u8,
    expected_bc: [READS_PER_PANEL]i8, // -1 for random decoy
};

pub fn buildPanel(seed: u64, barcode_len: u8) BarcodePanel {
    var prng = std.Random.Xoroshiro128.init(seed);
    const rng = prng.random();

    var panel: BarcodePanel = .{
        .barcode_len = barcode_len,
        .barcodes = @splat(@splat(0)),
        .peq0 = @splat(@splat(0)),
        .peq1 = @splat(@splat(0)),
    };

    var q: usize = 0;
    var attempts: usize = 0;
    while (q < LANES) {
        attempts += 1;
        var cand: [MAX_BARCODE_LEN]u8 = @splat(0);
        var gc: usize = 0;
        for (0..barcode_len) |i| {
            const b: u8 = @intCast(rng.intRangeLessThan(u8, 0, 4));
            cand[i] = b;
            if (b == 1 or b == 2) gc += 1;
        }
        // Require balanced GC (35%..65%) unless fallback after many attempts
        if (attempts < 500) {
            if (gc * 10 < barcode_len * 3 or gc * 10 > barcode_len * 7) continue;
            // Enforce minimum Hamming separation >= 4 from previously chosen barcodes
            var ok = true;
            for (0..q) |prev| {
                var diff: usize = 0;
                for (0..barcode_len) |i| {
                    if (cand[i] != panel.barcodes[prev][i]) diff += 1;
                }
                if (diff < 4) {
                    ok = false;
                    break;
                }
            }
            if (!ok) continue;
        }

        panel.barcodes[q] = cand;
        q += 1;
        attempts = 0;
    }

    // Build SIMD128 Peq vectors across 16 barcode lanes (word 0 = bits 0..7, word 1 = bits 8..15)
    for (0..5) |base| {
        var v0: [16]u8 = @splat(0);
        var v1: [16]u8 = @splat(0);
        for (0..LANES) |lane| {
            var m0: u8 = 0;
            var m1: u8 = 0;
            for (0..barcode_len) |pos| {
                if (panel.barcodes[lane][pos] == @as(u8, @intCast(base))) {
                    if (pos < 8) {
                        m0 |= (@as(u8, 1) << @intCast(pos));
                    } else {
                        m1 |= (@as(u8, 1) << @intCast(pos - 8));
                    }
                }
            }
            v0[lane] = m0;
            v1[lane] = m1;
        }
        panel.peq0[base] = v0;
        panel.peq1[base] = v1;
    }

    return panel;
}

pub fn generateReads(seed: u64, panel: *const BarcodePanel) ReadBatch {
    var prng = std.Random.Xoroshiro128.init(seed);
    const rng = prng.random();

    var batch: ReadBatch = undefined;
    const m: usize = panel.barcode_len;

    for (0..READS_PER_PANEL) |r| {
        // Fill read with random background flanking DNA
        for (0..READ_LEN) |p| {
            batch.reads[r][p] = rng.intRangeLessThan(u8, 0, 4);
        }

        // Every 8th read is an unbarcoded decoy; others embed a barcode with 0..2 edits
        if (r % 8 == 7) {
            batch.expected_bc[r] = -1;
            continue;
        }

        const target_bc: usize = (r * 5 + 3) % LANES;
        batch.expected_bc[r] = @intCast(target_bc);
        const start_pos: usize = 6 + (r % 12);
        const edit_kind: usize = r % 5; // 0: exact, 1: 1 sub, 2: 2 subs, 3: 1 del, 4: 1 ins

        var wp: usize = start_pos;
        for (0..m) |j| {
            var base = panel.barcodes[target_bc][j];
            if (edit_kind == 1 and j == m / 2) {
                base = (base + 1) % 4;
            } else if (edit_kind == 2 and (j == 2 or j == m - 3)) {
                base = (base + 2) % 4;
            } else if (edit_kind == 3 and j == m / 2) {
                // Deletion: skip this barcode base
                continue;
            } else if (edit_kind == 4 and j == m / 2) {
                // Insertion: emit an extra random base before this base
                batch.reads[r][wp] = (base + 3) % 4;
                wp += 1;
            }
            if (wp < READ_LEN) {
                batch.reads[r][wp] = base;
                wp += 1;
            }
        }
        // Inject occasional 'N' base outside or inside read to exercise ambiguous base handling
        if (r % 11 == 0) {
            batch.reads[r][start_pos + m + 4] = BASE_N;
        }
    }

    return batch;
}
