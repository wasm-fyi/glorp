const nat64 = @import("nat64.zig");
const ct = @import("conntrack.zig");

var g_table: ct.ConntrackTable = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

/// Relaxed-SIMD EWMA throughput & flow-churn telemetry aggregator
fn updateFlowTelemetrySimd(acc: @Vector(4, f32), pkts: f32, bytes: f32, exp_cnt: f32, active: f32) @Vector(4, f32) {
    const Vec4f = @Vector(4, f32);
    const alpha: Vec4f = @splat(0.125);
    const one_minus: Vec4f = @splat(0.875);
    const sample = Vec4f{ pkts, bytes, exp_cnt, active };
    return @mulAdd(Vec4f, sample, alpha, acc * one_minus);
}

export fn benchmark() u64 {
    g_table.init();

    const prefixes = [6]nat64.Nat64Prefix{
        .{ .prefix_bytes = .{ 0x00, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0 }, .len = .p96 },
        .{ .prefix_bytes = .{ 0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0 }, .len = .p32 },
        .{ .prefix_bytes = .{ 0x20, 0x01, 0x0d, 0xb8, 0x12, 0, 0, 0, 0, 0, 0, 0 }, .len = .p40 },
        .{ .prefix_bytes = .{ 0x20, 0x01, 0x0d, 0xb8, 0x12, 0x34, 0, 0, 0, 0, 0, 0 }, .len = .p48 },
        .{ .prefix_bytes = .{ 0x20, 0x01, 0x0d, 0xb8, 0x12, 0x34, 0x56, 0, 0, 0, 0, 0 }, .len = .p56 },
        .{ .prefix_bytes = .{ 0x20, 0x01, 0x0d, 0xb8, 0xaa, 0xbb, 0xcc, 0xdd, 0, 0, 0, 0 }, .len = .p64 },
    };

    const nat_pool_v4 = [8]u32{
        0xC633_6401, 0xC633_6402, 0xC633_6403, 0xC633_6404,
        0xCB00_7101, 0xCB00_7102, 0xCB00_7103, 0xCB00_7104,
    };

    var rng: u64 = 0x6052_C0FF_EE00_2026;
    var hash: u64 = 14695981039346656037;
    var telemetry: @Vector(4, f32) = @splat(0.0);
    var v4_hdr: [20]u8 = undefined;
    var rev_hits: u64 = 0;

    // 1,060,000 flow arrivals across 1M-slot memory64 conntrack table with
    // periodic timing-wheel expirations reclaiming slots for continuous churn
    const total_flows: usize = 1_060_000;
    for (0..total_flows) |i| {
        const r = splitmix64(&rng);
        const pfx = prefixes[i % prefixes.len];
        const remote_v4: u32 = 0x5D00_0000 +% @as(u32, @intCast(i * 7 + 13));
        const dst_v6 = nat64.synthesizeV6(pfx, remote_v4);

        var src_v6: [16]u8 = undefined;
        src_v6[0] = 0x20;
        src_v6[1] = 0x01;
        src_v6[2] = 0x0d;
        src_v6[3] = 0xb8;
        src_v6[4] = @intCast((i >> 24) & 0xFF);
        src_v6[5] = @intCast((i >> 16) & 0xFF);
        src_v6[6] = @intCast((i >> 8) & 0xFF);
        src_v6[7] = @intCast(i & 0xFF);
        src_v6[8] = @intCast((r >> 56) & 0xFF);
        src_v6[9] = @intCast((r >> 48) & 0xFF);
        src_v6[10] = @intCast((r >> 40) & 0xFF);
        src_v6[11] = @intCast((r >> 32) & 0xFF);
        src_v6[12] = @intCast((r >> 24) & 0xFF);
        src_v6[13] = @intCast((r >> 16) & 0xFF);
        src_v6[14] = @intCast((r >> 8) & 0xFF);
        src_v6[15] = @intCast(r & 0xFF);

        const sport: u16 = @intCast(1024 + (i % 60000));
        const dport: u16 = if (i % 3 == 0) 443 else if (i % 3 == 1) 80 else 53;
        const proto: u8 = if (i % 10 == 9) 58 else if (i % 3 == 2) 17 else 6;

        const extracted_v4 = nat64.extractV4(pfx, &dst_v6) orelse return 0xDEAD_6052;
        const xlate_src_v4 = nat_pool_v4[i & 7];
        const ttl_ticks: u32 = if (i < 60_000) 20 + @as(u32, @intCast(i & 63)) else 300 + @as(u32, @intCast(i & 255));

        if (g_table.insertFlow(&src_v6, &dst_v6, xlate_src_v4, extracted_v4, sport, dport, proto, ttl_ticks, 128 + @as(u32, @intCast(i & 511)))) |idx| {
            // Sampled stateful lookups, TCP state transitions & RFC 7915 header translation
            if ((i & 31) == 0) {
                if (g_table.lookupForward(&src_v6, &dst_v6, sport, dport, proto)) |found| {
                    g_table.transitionFlow(found, 0x10, 512, ttl_ticks + 60);
                    const e = &g_table.flows[found];
                    const tr = nat64.translateV6ToV4(
                        &e.src_v6,
                        &e.dst_v6,
                        e.xlate_src_v4,
                        e.xlate_dst_v4,
                        e.proto,
                        64,
                        64,
                        0x4A2B,
                        &v4_hdr,
                    );
                    hash = fnvMix(hash, tr.l4_csum);
                    hash = fnvMix(hash, v4_hdr[10]);

                    if (g_table.lookupReverse(e.xlate_src_v4, e.xlate_dst_v4, e.xlate_port, e.dst_port, e.proto)) |_| {
                        rev_hits += 1;
                    }
                }
            }
            _ = idx;
        }

        // Advance timing wheel every 4096 arrivals to expire old flows & reclaim memory64 slots
        if ((i & 4095) == 4095) {
            const exp_cnt = g_table.advanceTick();
            telemetry = updateFlowTelemetrySimd(
                telemetry,
                @floatFromInt(i & 4095),
                @floatFromInt(g_table.total_inserted),
                @floatFromInt(exp_cnt),
                @floatFromInt(g_table.active_count),
            );
        }
    }

    hash = fnvMix(hash, g_table.total_inserted);
    hash = fnvMix(hash, g_table.total_expired);
    hash = fnvMix(hash, g_table.active_count);
    hash = fnvMix(hash, rev_hits);
    const t_arr: [4]f32 = telemetry;
    for (t_arr) |tv| {
        const q: i64 = @intFromFloat(@round(@as(f64, tv)));
        hash = fnvMix(hash, @bitCast(q));
    }

    return hash;
}
