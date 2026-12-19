const std = @import("std");
const m3u8 = @import("m3u8.zig");

pub const AbrDecision = struct {
    variant_idx: usize,
    bitrate_bps: u64,
    buffer_ms_after: u32,
    download_ms: u32,
    rebuffer_ms: u32,
};

pub const AbrSessionStats = struct {
    switches: u32,
    rebuffers: u32,
    total_bytes_fetched: u64,
    avg_bitrate_kbps: u64,
    qoe_score: u64,
};

/// Hybrid Throughput + BOLA-inspired Buffer-Aware ABR selector.
/// Uses floating-point utility curves converted via nontrapping fptoint (`@intFromFloat`).
pub fn selectVariantBola(
    variants: []const m3u8.StreamVariant,
    est_bw_bps: f64,
    buffer_ms: u32,
    max_height: u32,
    prev_idx: usize,
) usize {
    if (variants.len == 0) return 0;

    // BOLA parameters: V = (B_max - B_min) / (u_max + gamma*p)
    const buf_s: f64 = @as(f64, @floatFromInt(buffer_ms)) / 1000.0;
    const min_bw: f64 = @floatFromInt(@max(variants[0].bandwidth, 1));
    const v_param: f64 = 12.0;
    const gamma: f64 = 5.0;

    var best_idx: usize = 0;
    var best_score: f64 = -1.0e18;

    for (variants, 0..) |v, i| {
        if (v.height > max_height) continue;
        const bw_f: f64 = @floatFromInt(@max(v.bandwidth, 1));
        const avg_f: f64 = @floatFromInt(@max(v.avg_bandwidth, 1));

        // Throughput safety guard: avoid variants > 85% of harmonic bandwidth estimate
        // unless buffer has ample cushion (> 14s)
        if (avg_f > est_bw_bps * 0.85 and buf_s < 14.0 and i > 0) continue;

        const utility: f64 = @log(bw_f / min_bw);
        var score: f64 = (v_param * utility + v_param * gamma - buf_s) / (bw_f / 1_000_000.0);

        // Mild hysteresis bonus for staying on current rung to reduce quality oscillation
        if (i == prev_idx) {
            score += 0.25;
        }
        if (score > best_score) {
            best_score = score;
            best_idx = i;
        }
    }

    return best_idx;
}

pub fn simulateAbrSession(
    master: *const m3u8.MasterPlaylist,
    media_rungs: []const m3u8.MediaPlaylist,
    bw_trace_kbps: []const u32,
) AbrSessionStats {
    if (master.variants.items.len == 0 or media_rungs.len == 0) {
        return .{ .switches = 0, .rebuffers = 0, .total_bytes_fetched = 0, .avg_bitrate_kbps = 0, .qoe_score = 0 };
    }

    const num_segs = media_rungs[0].segments.items.len;
    var buffer_ms: u32 = 4000;
    var cur_idx: usize = 0;
    var ewma_bw_bps: f64 = @as(f64, @floatFromInt(bw_trace_kbps[0])) * 1000.0;

    var switches: u32 = 0;
    var rebuffers: u32 = 0;
    var total_bytes: u64 = 0;
    var sum_kbps: u64 = 0;
    var qoe_acc: i64 = 0;

    for (0..num_segs) |s_idx| {
        const net_kbps = bw_trace_kbps[s_idx % bw_trace_kbps.len];
        const net_bps: f64 = @as(f64, @floatFromInt(net_kbps)) * 1000.0;

        // If upcoming segment has SCTE-35 cue marker, prefer conservative bitrate cap
        const seg_ref = media_rungs[cur_idx].segments.items[s_idx];
        const max_h: u32 = if (seg_ref.has_cue_marker) 1080 else 2160;

        const next_idx = selectVariantBola(
            master.variants.items,
            ewma_bw_bps,
            buffer_ms,
            max_h,
            cur_idx,
        );
        if (next_idx != cur_idx) {
            const delta_kbps: i64 = @as(i64, @intCast(master.variants.items[next_idx].bandwidth / 1000)) -
                @as(i64, @intCast(master.variants.items[cur_idx].bandwidth / 1000));
            qoe_acc -%= if (delta_kbps < 0) -delta_kbps else @divTrunc(delta_kbps, 2);
            switches +%= 1;
            cur_idx = next_idx;
        }

        const chosen_pl = &media_rungs[@min(cur_idx, media_rungs.len - 1)];
        const seg = chosen_pl.segments.items[s_idx];
        const seg_bytes: u64 = if (seg.byte_len > 0) seg.byte_len else (master.variants.items[cur_idx].bandwidth * seg.duration_ms) / 8000;
        total_bytes +%= seg_bytes;

        const bits_f: f64 = @floatFromInt(seg_bytes * 8);
        const dl_ms_f: f64 = @min(@max((bits_f / @max(net_bps, 1000.0)) * 1000.0, 1.0), 60_000.0);
        const dl_ms: u32 = @intFromFloat(dl_ms_f);

        if (dl_ms > buffer_ms) {
            const stall = dl_ms - buffer_ms;
            rebuffers +%= 1;
            qoe_acc -%= @as(i64, @intCast(stall)) * 4;
            buffer_ms = seg.duration_ms;
        } else {
            buffer_ms = @min(buffer_ms - dl_ms + seg.duration_ms, 30_000);
        }

        // Update EWMA throughput estimator (with nontrapping fptoint-safe bounds)
        const sample_bps: f64 = @min(@max((bits_f * 1000.0) / @max(dl_ms_f, 1.0), 50_000.0), 100_000_000.0);
        ewma_bw_bps = 0.7 * ewma_bw_bps + 0.3 * sample_bps;

        const chosen_kbps: u64 = master.variants.items[cur_idx].bandwidth / 1000;
        sum_kbps +%= chosen_kbps;
        qoe_acc +%= @as(i64, @intCast(chosen_kbps));
    }

    return .{
        .switches = switches,
        .rebuffers = rebuffers,
        .total_bytes_fetched = total_bytes,
        .avg_bitrate_kbps = if (num_segs > 0) sum_kbps / num_segs else 0,
        .qoe_score = @bitCast(qoe_acc),
    };
}
