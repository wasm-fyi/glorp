const std = @import("std");
const m3u8 = @import("m3u8.zig");
const abr = @import("abr.zig");
const corpus = @import("corpus.zig");

/// 2 MiB Memory64 arena, reset on every benchmark() call.
var g_arena: [2 * 1024 * 1024]u8 align(16) = undefined;

const BW_TRACE_A = [_]u32{ 1200, 1500, 2400, 3800, 5800, 7200, 16000, 17500, 4200, 1900, 950, 2800, 6400, 9500 };
const BW_TRACE_B = [_]u32{ 8500, 7800, 6400, 3200, 1400, 650, 450, 700, 1600, 3900, 6800, 14000, 15200, 11000 };

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena);
    const alloc = fba.allocator();

    const master = m3u8.parseMasterPlaylist(alloc, corpus.MASTER_M3U8) catch return 0;

    var media_rungs: [6]m3u8.MediaPlaylist = undefined;
    for (master.variants.items, 0..) |v, idx| {
        if (idx >= 6) break;
        const text = corpus.buildMediaPlaylistText(alloc, idx, v.bandwidth, 140) catch return 0;
        media_rungs[idx] = m3u8.parseMediaPlaylist(alloc, text) catch return 0;
    }

    const stats_a = abr.simulateAbrSession(&master, &media_rungs, &BW_TRACE_A);
    const stats_b = abr.simulateAbrSession(&master, &media_rungs, &BW_TRACE_B);

    var hasher = std.crypto.hash.Blake3.init(.{});
    const header_info = [_]u64{
        master.version,
        master.variants.items.len,
        master.renditions.items.len,
        master.tags.items.len,
    };
    hasher.update(std.mem.sliceAsBytes(&header_info));

    for (master.variants.items) |v| {
        hasher.update(v.uri);
        hasher.update(v.codecs);
        const vmeta = [_]u64{ v.bandwidth, v.avg_bandwidth, v.width, v.height, v.frame_rate_milli };
        hasher.update(std.mem.sliceAsBytes(&vmeta));
    }

    for (media_rungs) |pl| {
        const pmeta = [_]u64{ pl.tags.items.len, pl.keys.items.len, pl.segments.items.len, pl.cues.items.len };
        hasher.update(std.mem.sliceAsBytes(&pmeta));
        for (pl.segments.items) |seg| {
            const smeta = [_]u64{
                seg.duration_ms,
                seg.byte_len,
                seg.byte_off,
                seg.key_idx,
                seg.map_idx,
                @intFromBool(seg.discontinuity),
                @intFromBool(seg.has_cue_marker),
            };
            hasher.update(std.mem.sliceAsBytes(&smeta));
        }
        for (pl.cues.items) |cue| {
            const cmeta = [_]u64{ cue.segment_idx, @intFromBool(cue.is_cue_out), cue.planned_dur_ms, cue.scte35_tag };
            hasher.update(std.mem.sliceAsBytes(&cmeta));
        }
    }

    const abr_words = [_]u64{
        stats_a.switches,
        stats_a.rebuffers,
        stats_a.total_bytes_fetched,
        stats_a.avg_bitrate_kbps,
        stats_a.qoe_score,
        stats_b.switches,
        stats_b.rebuffers,
        stats_b.total_bytes_fetched,
        stats_b.avg_bitrate_kbps,
        stats_b.qoe_score,
    };
    hasher.update(std.mem.sliceAsBytes(&abr_words));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
