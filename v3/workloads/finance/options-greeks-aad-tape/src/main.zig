const std = @import("std");
const tape_mod = @import("tape.zig");
const model_mod = @import("mc_model.zig");
const greeks_mod = @import("greeks.zig");

const WengertTape = tape_mod.WengertTape;
const NUM_PARAMS = tape_mod.NUM_PARAMS;

/// Static Memory64 Wengert tape (~60 MiB backing 1.5M+ AD nodes & adjoints).
var g_tape: WengertTape = undefined;

inline fn quantizeSatI64(v: f64, scale: f64) i64 {
    const s = v * scale;
    if (s >= 9.0e15) return 9_000_000_000_000_000;
    if (s <= -9.0e15) return -9_000_000_000_000_000;
    return @intFromFloat(s);
}

export fn benchmark() callconv(.c) u64 {
    const params = model_mod.defaultModelParams();
    const res = greeks_mod.runAadPricing(&g_tape, &params, 384);

    var quantized: [NUM_PARAMS + 4]i64 = undefined;
    quantized[0] = quantizeSatI64(res.price, 100_000.0);
    quantized[1] = quantizeSatI64(res.std_err, 100_000.0);
    quantized[2] = quantizeSatI64(res.fd_delta0, 1_000_000.0);
    quantized[3] = @intCast(res.total_nodes);

    for (0..NUM_PARAMS) |k| {
        quantized[4 + k] = quantizeSatI64(res.greeks[k], 1_000_000.0);
    }

    return std.hash.Wyhash.hash(0x4141445f_47524545, std.mem.sliceAsBytes(&quantized));
}
