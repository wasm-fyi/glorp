const std = @import("std");

pub const MASTER_M3U8: []const u8 =
    \\#EXTM3U
    \\#EXT-X-VERSION:7
    \\#EXT-X-INDEPENDENT-SEGMENTS
    \\#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac-stereo",NAME="English",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="audio/en/prog.m3u8"
    \\#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac-stereo",NAME="Espanol",LANGUAGE="es",DEFAULT=NO,AUTOSELECT=YES,URI="audio/es/prog.m3u8"
    \\#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English CC",LANGUAGE="en",DEFAULT=YES,AUTOSELECT=YES,URI="subs/en.m3u8"
    \\#EXT-X-STREAM-INF:BANDWIDTH=480000,AVERAGE-BANDWIDTH=420000,RESOLUTION=426x240,FRAME-RATE=29.970,CODECS="avc1.42e01e,mp4a.40.2",AUDIO="aac-stereo",SUBTITLES="subs"
    \\v240p/media.m3u8
    \\#EXT-X-STREAM-INF:BANDWIDTH=920000,AVERAGE-BANDWIDTH=800000,RESOLUTION=640x360,FRAME-RATE=29.970,CODECS="avc1.4d401f,mp4a.40.2",AUDIO="aac-stereo",SUBTITLES="subs"
    \\v360p/media.m3u8
    \\#EXT-X-STREAM-INF:BANDWIDTH=1850000,AVERAGE-BANDWIDTH=1600000,RESOLUTION=960x540,FRAME-RATE=29.970,CODECS="avc1.4d401f,mp4a.40.2",AUDIO="aac-stereo",SUBTITLES="subs"
    \\v540p/media.m3u8
    \\#EXT-X-STREAM-INF:BANDWIDTH=3400000,AVERAGE-BANDWIDTH=2900000,RESOLUTION=1280x720,FRAME-RATE=59.940,CODECS="avc1.640020,mp4a.40.2",AUDIO="aac-stereo",SUBTITLES="subs"
    \\v720p/media.m3u8
    \\#EXT-X-STREAM-INF:BANDWIDTH=6200000,AVERAGE-BANDWIDTH=5400000,RESOLUTION=1920x1080,FRAME-RATE=59.940,CODECS="avc1.64002a,mp4a.40.2",AUDIO="aac-stereo",SUBTITLES="subs"
    \\v1080p/media.m3u8
    \\#EXT-X-STREAM-INF:BANDWIDTH=14500000,AVERAGE-BANDWIDTH=12400000,RESOLUTION=3840x2160,FRAME-RATE=59.940,CODECS="hvc1.2.4.L150.b0,mp4a.40.2",AUDIO="aac-stereo",SUBTITLES="subs"
    \\v2160p/media.m3u8
    \\
;

pub fn buildMediaPlaylistText(
    alloc: std.mem.Allocator,
    rung_idx: usize,
    bitrate_bps: u64,
    num_segments: usize,
) ![]const u8 {
    var buf: std.ArrayList(u8) = .empty;
    var tmp: [256]u8 = undefined;

    try buf.appendSlice(alloc, "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:100\n#EXT-X-DISCONTINUITY-SEQUENCE:2\n#EXT-X-PLAYLIST-TYPE:VOD\n");
    const map_line = try std.fmt.bufPrint(&tmp, "#EXT-X-MAP:URI=\"rung{d}/init.mp4\",BYTERANGE=\"720@0\"\n", .{rung_idx});
    try buf.appendSlice(alloc, map_line);

    var cur_off: u64 = 720;
    for (0..num_segments) |i| {
        if ((i % 24) == 0) {
            const iv_val: u64 = 0x1000 + @as(u64, @intCast(i));
            const key_line = try std.fmt.bufPrint(
                &tmp,
                "#EXT-X-KEY:METHOD=AES-128,URI=\"https://keys.example/k/{d}\",IV=0x{x:0>16}\n",
                .{ i / 24, iv_val },
            );
            try buf.appendSlice(alloc, key_line);
        }
        if (i > 0 and (i % 45) == 0) {
            try buf.appendSlice(alloc, "#EXT-X-DISCONTINUITY\n");
            const dt_line = try std.fmt.bufPrint(
                &tmp,
                "#EXT-X-DATERANGE:ID=\"ad-{d}\",START-DATE=\"2026-12-18T12:00:{d:0>2}Z\",PLANNED-DURATION=15.000,SCTE35-OUT=0xFC3025000000000{x:0>4}\n",
                .{ i, @mod(i, 60), i },
            );
            try buf.appendSlice(alloc, dt_line);
            try buf.appendSlice(alloc, "#EXT-X-CUE-OUT:15.000\n");
        } else if (i > 0 and (i % 45) == 4) {
            try buf.appendSlice(alloc, "#EXT-X-CUE-IN\n");
        }

        const dur_ms: u64 = 4000 - ((i % 5) * 80);
        const dur_s = dur_ms / 1000;
        const dur_rem = dur_ms % 1000;
        const seg_len: u64 = (bitrate_bps * dur_ms) / 8000 + ((i & 7) * 512);

        const extinf_line = try std.fmt.bufPrint(&tmp, "#EXTINF:{d}.{d:0>3},seg-{d}\n", .{ dur_s, dur_rem, i });
        try buf.appendSlice(alloc, extinf_line);

        if ((i & 1) == 0) {
            const br_line = try std.fmt.bufPrint(&tmp, "#EXT-X-BYTERANGE:{d}@{d}\n", .{ seg_len, cur_off });
            try buf.appendSlice(alloc, br_line);
        } else {
            // Implicit offset continuation per RFC 8216 §4.3.2.2
            const br_line = try std.fmt.bufPrint(&tmp, "#EXT-X-BYTERANGE:{d}\n", .{seg_len});
            try buf.appendSlice(alloc, br_line);
        }
        cur_off +%= seg_len;

        const uri_line = try std.fmt.bufPrint(&tmp, "rung{d}/media_chunk.m4s\n", .{rung_idx});
        try buf.appendSlice(alloc, uri_line);
    }

    try buf.appendSlice(alloc, "#EXT-X-ENDLIST\n");
    return buf.items;
}
