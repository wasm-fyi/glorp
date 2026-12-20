const std = @import("std");
const scenario = @import("scenario.zig");

fn mix64(h: u64, x: u64) u64 {
    var z = h ^ x;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn quantize(v: f64, scale: f64) u64 {
    if (!std.math.isFinite(v)) return 0;
    const i: i64 = @intFromFloat(@round(v * scale));
    return @bitCast(i);
}

pub export fn benchmark() u64 {
    var acc: u64 = 0xcbf29ce484222325;

    const s1 = scenario.runCtrvScenario(0x554b4601, 0.08);
    if (!(s1.rmse_ukf < s1.rmse_raw)) @trap();
    acc = mix64(acc, quantize(s1.rmse_ukf, 1000.0));
    acc = mix64(acc, quantize(s1.mean_nis, 1000.0));
    acc = mix64(acc, s1.hash_acc);

    const s2 = scenario.runCtrvScenario(0x554b4602, -0.11);
    if (!(s2.rmse_ukf < s2.rmse_raw)) @trap();
    acc = mix64(acc, quantize(s2.rmse_ukf, 1000.0));
    acc = mix64(acc, quantize(s2.mean_nis, 1000.0));
    acc = mix64(acc, s2.hash_acc);

    const s3 = scenario.runBallisticScenario(0x554b4603);
    if (!(s3.rmse_ukf < s3.rmse_raw)) @trap();
    acc = mix64(acc, quantize(s3.rmse_ukf, 1000.0));
    acc = mix64(acc, quantize(s3.mean_nis, 1000.0));
    acc = mix64(acc, s3.hash_acc);

    var buf: [24]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], s1.hash_acc, .little);
    std.mem.writeInt(u64, buf[8..16], s2.hash_acc, .little);
    std.mem.writeInt(u64, buf[16..24], s3.hash_acc, .little);
    const xxh = std.hash.XxHash64.hash(acc, &buf);

    return mix64(acc, xxh);
}
