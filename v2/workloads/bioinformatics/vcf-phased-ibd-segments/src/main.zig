const std = @import("std");
const ibd = @import("ibd.zig");

var g_heap: [2 * 1024 * 1024]u8 = undefined;
var g_cohort: ibd.Cohort = undefined;

fn verifyPlantedRecall(cohort: *const ibd.Cohort, segs: []const ibd.IbdSegment) bool {
    var covered_planted: usize = 0;
    for (0..cohort.n_planted) |p_idx| {
        const pt = cohort.planted[p_idx];
        const pt_len = pt.end_snp - pt.start_snp;
        var best_ov: u32 = 0;
        var saw_switch = false;

        for (segs) |s| {
            const same_pair = (s.hap_a == pt.hap_a and s.hap_b == pt.hap_b) or
                (s.hap_a == pt.hap_b and s.hap_b == pt.hap_a) or
                (pt.has_switch and (s.hap_a == pt.hap_a and (s.hap_b == (pt.hap_b ^ 1))));
            if (!same_pair) continue;

            const ov_s = @max(s.start_snp, pt.start_snp);
            const ov_e = @min(s.end_snp, pt.end_snp);
            if (ov_e > ov_s) {
                const ov = ov_e - ov_s;
                if (ov > best_ov) best_ov = ov;
                if (s.switch_count > 0) saw_switch = true;
            }
        }

        if (best_ov * 10 >= pt_len * 8) {
            if (!pt.has_switch or saw_switch) {
                covered_planted += 1;
            }
        }
    }
    return covered_planted == cohort.n_planted;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap);
    const alloc = fba.allocator();

    var rng: u64 = 0xA0761D6478BD642F;
    ibd.synthesizeCohort(&g_cohort, &rng);

    const segs = ibd.detectIbdSegments(&g_cohort, alloc, 1.8, 3.0, 80) catch return 0xDEAD0001;

    if (!verifyPlantedRecall(&g_cohort, segs)) {
        return 0xDEAD0002;
    }

    var h = std.hash.Fnv1a_64.init();
    var buf: [16]u8 = undefined;
    for (segs) |s| {
        std.mem.writeInt(u16, buf[0..2], s.hap_a, .little);
        std.mem.writeInt(u16, buf[2..4], s.hap_b, .little);
        std.mem.writeInt(u32, buf[4..8], s.start_snp, .little);
        std.mem.writeInt(u32, buf[8..12], s.end_snp, .little);
        std.mem.writeInt(u32, buf[12..16], s.cm_len_q16 ^ (@as(u32, s.switch_count) << 16) ^ s.discord_count, .little);
        h.update(&buf);
    }

    // Also mix bit-packed haplotype word popcounts across samples
    for (0..ibd.NUM_HAPS) |hp| {
        var pop: u64 = 0;
        for (0..ibd.NUM_WORDS) |w| {
            pop +%= @popCount(g_cohort.words[hp][w]);
        }
        std.mem.writeInt(u64, buf[0..8], pop, .little);
        h.update(buf[0..8]);
    }

    return h.final();
}
