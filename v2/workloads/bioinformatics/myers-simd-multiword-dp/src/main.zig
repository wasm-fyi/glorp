const barcodes = @import("barcodes.zig");
const myers = @import("myers_simd.zig");

fn fnv1a64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    const panel_lengths = [barcodes.NUM_PANELS]u8{ 12, 14, 15, 16 };
    const max_edits: i16 = 2;

    var hash: u64 = 14695981039346656037;
    var total_matched: u32 = 0;
    var total_correct: u32 = 0;
    var total_decoy_rejected: u32 = 0;

    for (0..barcodes.NUM_PANELS) |p_idx| {
        const b_len = panel_lengths[p_idx];
        const panel = barcodes.buildPanel(0x5A17_0001_0000_0000 + @as(u64, p_idx) * 97, b_len);
        const batch = barcodes.generateReads(0xBEEF_0002_0000_0000 + @as(u64, p_idx) * 131, &panel);

        for (0..barcodes.READS_PER_PANEL) |r_idx| {
            const read = batch.reads[r_idx][0..];
            const res = myers.myersSimd16(&panel, read, max_edits);

            // Cross-verify SIMD128 Myers against exact scalar Wagner-Fischer DP on a representative subset
            if (r_idx < 12) {
                for (0..barcodes.LANES) |lane| {
                    const scalar_d = myers.scalarSemiGlobalEditDist(panel.barcodes[lane][0..b_len], read);
                    if (res.min_dists[lane] != scalar_d) {
                        return 0xDEAD_0000_0000_0000 | (@as(u64, p_idx) << 16) | (@as(u64, r_idx) << 8) | @as(u64, lane);
                    }
                }
            }

            if (res.best_lane >= 0) {
                total_matched += 1;
                if (res.best_lane == batch.expected_bc[r_idx]) {
                    total_correct += 1;
                }
            } else if (batch.expected_bc[r_idx] < 0) {
                total_decoy_rejected += 1;
            }

            // Fold sign-extended lane distances, best lane, and endpoint into checksum
            for (0..barcodes.LANES) |lane| {
                const signed_d: i32 = res.min_dists[lane];
                hash = fnv1a64(hash, @bitCast(@as(i64, signed_d)));
            }
            const signed_lane: i32 = res.best_lane;
            hash = fnv1a64(hash, @bitCast(@as(i64, signed_lane)));
            if (res.best_lane >= 0) {
                const bl: usize = @intCast(res.best_lane);
                hash = fnv1a64(hash, @bitCast(@as(i64, res.best_end_pos[bl])));
            }
        }
    }

    // Sanity check: demultiplexing must classify >90% of true reads accurately
    if (total_correct < 300 or total_decoy_rejected < 40) {
        return 0xDEAD_BAD0_0000_0000 | @as(u64, total_correct);
    }

    hash = fnv1a64(hash, total_matched);
    hash = fnv1a64(hash, total_correct);
    hash = fnv1a64(hash, total_decoy_rejected);
    return hash;
}
