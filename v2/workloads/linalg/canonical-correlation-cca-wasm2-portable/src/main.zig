const std = @import("std");
const XxHash64 = std.hash.XxHash64;
const cca = @import("cca.zig");

var arena_buf: [1024 * 1024]u8 align(16) = undefined;

fn quantize(val: f64, scale: f64) i64 {
    const scaled = val * scale;
    if (!std.math.isFinite(scaled)) return 0;
    return @as(i64, @intFromFloat(@round(scaled)));
}

fn updateHashI64(hasher: *XxHash64, v: i64) void {
    const bits: u64 = @bitCast(v);
    var le: [8]u8 = undefined;
    std.mem.writeInt(u64, &le, bits, .little);
    hasher.update(&le);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    var hasher = XxHash64.init(0xCCA0_2026_0017_0001);

    for (cca.INSTANCES, 0..) |spec, idx| {
        fba.reset();
        const report = cca.runCcaInstance(fba.allocator(), spec) catch return 0;

        // Verify numerical invariants: whitening, SVD reconstruction, canonical orthonormality
        if (report.whitening_err_x > 1.0e-9 or
            report.whitening_err_y > 1.0e-9 or
            report.svd_recon_err > 1.0e-9 or
            report.ortho_err_a > 1.0e-9 or
            report.ortho_err_b > 1.0e-9 or
            report.cross_diag_err > 1.0e-9)
        {
            return 0;
        }

        // Verify dominant latent canonical signal was recovered on both training and validation views
        if (report.singular_values[0] < 0.60 or report.val_correlations[0] < 0.45) {
            return 0;
        }

        for (0..report.k) |j| {
            if (j + 1 < report.k and report.singular_values[j] + 1.0e-12 < report.singular_values[j + 1]) {
                return 0;
            }
            updateHashI64(&hasher, quantize(report.singular_values[j], 1.0e9));
            updateHashI64(&hasher, quantize(report.val_correlations[j], 1.0e8));
        }

        updateHashI64(&hasher, quantize(report.a_norm, 1.0e8));
        updateHashI64(&hasher, quantize(report.b_norm, 1.0e8));
        updateHashI64(&hasher, @intCast(idx));
        updateHashI64(&hasher, @intCast(report.k));
    }

    return hasher.final();
}
