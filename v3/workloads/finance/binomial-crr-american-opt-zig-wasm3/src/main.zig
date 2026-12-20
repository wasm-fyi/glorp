const std = @import("std");
const crr = @import("crr.zig");

var arena_buf: [64 * 1024]u8 = undefined;

fn hashF64(h: *std.hash.XxHash64, x: f64) void {
    const q: i64 = @intFromFloat(@round(x * 1_000_000.0));
    var buf: [8]u8 = undefined;
    std.mem.writeInt(i64, &buf, q, .little);
    h.update(&buf);
}

fn hashU32(h: *std.hash.XxHash64, x: u32) void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, x, .little);
    h.update(&buf);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const allocator = fba.allocator();

    var hasher = std.hash.XxHash64.init(0x9E3779B97F4A7C15);

    const cash_divs = [_]crr.Dividend{
        .{ .time = 0.25, .amount = 1.25, .is_proportional = false },
        .{ .time = 0.75, .amount = 1.35, .is_proportional = false },
        .{ .time = 1.25, .amount = 1.40, .is_proportional = false },
    };
    const prop_divs = [_]crr.Dividend{
        .{ .time = 0.30, .amount = 0.015, .is_proportional = true },
        .{ .time = 0.80, .amount = 0.018, .is_proportional = true },
    };
    const no_divs = [_]crr.Dividend{};

    const spots = [_]f64{ 90.0, 100.0, 110.0 };
    const strikes = [_]f64{ 85.0, 95.0, 100.0, 105.0, 115.0 };
    const vols = [_]f64{ 0.18, 0.28, 0.42 };
    const maturities = [_]f64{ 0.5, 1.0, 1.5 };
    const styles = [_]crr.ExerciseStyle{ .american, .bermudan, .european };
    const kinds = [_]crr.OptionKind{ .put, .call };

    for (spots) |spot| {
        for (strikes) |strike| {
            for (vols) |vol| {
                for (maturities, 0..) |mat, mi| {
                    for (styles, 0..) |style, si| {
                        for (kinds) |kind| {
                            const divs: []const crr.Dividend = switch ((mi + si) % 3) {
                                0 => &cash_divs,
                                1 => &prop_divs,
                                else => &no_divs,
                            };
                            const steps: usize = if (mi == 2) 120 else 80;
                            const res = crr.priceCrr(allocator, .{
                                .spot = spot,
                                .strike = strike,
                                .rate = 0.045,
                                .div_yield = if (divs.len == 0) 0.02 else 0.0,
                                .vol = vol,
                                .maturity = mat,
                                .steps = steps,
                                .kind = kind,
                                .style = style,
                                .bermudan_stride = 8,
                                .dividends = divs,
                            }) catch return 0xDEAD;

                            hashF64(&hasher, res.price);
                            hashF64(&hasher, res.delta);
                            hashF64(&hasher, res.gamma);
                            hashF64(&hasher, res.theta);
                            hashU32(&hasher, res.early_exercise_nodes);
                        }
                    }
                }
            }
        }
    }

    return hasher.final();
}
