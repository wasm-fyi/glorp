const std = @import("std");
const fft_odf = @import("fft_odf.zig");
const tempo_comb = @import("tempo_comb.zig");
const dp_beat = @import("dp_beat.zig");

extern "env" fn trellis_reset() void;

var heap_buf: [512 * 1024]u8 align(16) = undefined;

fn mix64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    trellis_reset();

    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var stft = fft_odf.StftState.init();
    const odf = stft.computeTrackODF(alloc) catch return 0xDEAD0001;
    const tempo = tempo_comb.estimateTempogram(alloc, odf) catch return 0xDEAD0002;
    const beats = dp_beat.trackBeatsDP(odf, tempo.local_lag);

    var h = std.hash.Wyhash.hash(0xB9A72026, std.mem.sliceAsBytes(odf));
    h = mix64(h, beats.beat_checksum);
    h = mix64(h, @as(u64, beats.num_beats));
    h = mix64(h, @as(u64, @intFromFloat(tempo.global_bpm * 100.0)));
    h = mix64(h, @as(u64, @intFromFloat(beats.mean_ibi_frames * 1000.0)));
    h = mix64(h, @as(u64, @intFromFloat(beats.rubato_std_frames * 1000.0)));
    h = mix64(h, @as(u64, @intFromFloat(beats.final_score * 100.0)));
    h = mix64(h, @as(u64, @intFromFloat(tempo.tempogram_energy * 100.0)));
    return h;
}
