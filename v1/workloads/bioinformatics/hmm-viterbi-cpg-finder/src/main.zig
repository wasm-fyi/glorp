const std = @import("std");
const mod = @import("cpg_model.zig");
const vit = @import("viterbi.zig");
const gen = @import("seq_gen.zig");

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

    var hasher = std.hash.XxHash64.init(0x4370475669746572);

    const model = mod.CpGModel.init(0.992, 0.997, 0.001);

    const contig_lens = [_]usize{ 3072, 4096, 4096 };
    for (contig_lens, 0..) |clen, ci| {
        const gt = gen.synthGenomicContig(alloc, 0x9988776655 + @as(u64, ci) * 1013, clen) catch return 1;
        const summary = vit.decodeViterbi(alloc, &model, gt.seq) catch return 2;
        if (!summary.verified) return 100 + @as(u64, ci);

        // Compute base-level true positives against planted ground truth
        var tp: u32 = 0;
        var gt_plus: u32 = 0;
        for (0..clen) |i| {
            if (gt.labels[i] == 1) gt_plus += 1;
        }
        for (summary.islands) |isl| {
            for (isl.start..isl.end) |p| {
                if (gt.labels[p] == 1) tp += 1;
            }
            hashU32(&hasher, isl.start);
            hashU32(&hasher, isl.end);
            hashU32(&hasher, isl.gc_permille);
            hashU32(&hasher, isl.cpg_oe_permille);
        }

        hashU32(&hasher, @intCast(summary.islands.len));
        hashU32(&hasher, summary.plus_bases);
        hashU32(&hasher, tp);
        hashU32(&hasher, gt_plus);
        hashF64Quant(&hasher, summary.best_log_prob, 100.0);

        alloc.free(summary.islands);
        alloc.free(gt.seq);
        alloc.free(gt.labels);
    }

    return hasher.final();
}
