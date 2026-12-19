const std = @import("std");

pub const TagKind = enum(u8) {
    extm3u,
    version,
    independent_segments,
    target_duration,
    media_sequence,
    discontinuity_seq,
    playlist_type,
    media_rendition,
    stream_inf,
    map_init,
    key_drm,
    extinf,
    byterange,
    discontinuity,
    program_date_time,
    daterange,
    cue_out,
    cue_in,
    endlist,
};

pub const TagSlice = struct {
    kind: TagKind,
    line_num: u32,
    raw: []const u8,
};

pub const StreamVariant = struct {
    bandwidth: u64,
    avg_bandwidth: u64,
    width: u32,
    height: u32,
    frame_rate_milli: u32,
    codecs: []const u8,
    audio_group: []const u8,
    uri: []const u8,
};

pub const MediaRendition = struct {
    kind: []const u8,
    group_id: []const u8,
    name: []const u8,
    language: []const u8,
    is_default: bool,
    autoselect: bool,
};

pub const KeyMethod = enum(u8) {
    none = 0,
    aes_128 = 1,
    sample_aes = 2,
};

pub const KeyInfo = struct {
    method: KeyMethod,
    uri: []const u8,
    iv_hi: u64,
    iv_lo: u64,
};

pub const CueMarker = struct {
    segment_idx: u32,
    is_cue_out: bool,
    planned_dur_ms: u32,
    scte35_tag: u64,
};

pub const ByteRangeSegment = struct {
    uri: []const u8,
    duration_ms: u32,
    byte_len: u64,
    byte_off: u64,
    key_idx: u16,
    map_idx: u16,
    discontinuity: bool,
    has_cue_marker: bool,
};

pub const MasterPlaylist = struct {
    version: u32,
    independent_segments: bool,
    tags: std.ArrayList(TagSlice),
    renditions: std.ArrayList(MediaRendition),
    variants: std.ArrayList(StreamVariant),
};

pub const MediaPlaylist = struct {
    version: u32,
    target_duration_ms: u32,
    media_sequence: u64,
    discontinuity_seq: u64,
    is_vod: bool,
    has_endlist: bool,
    tags: std.ArrayList(TagSlice),
    keys: std.ArrayList(KeyInfo),
    segments: std.ArrayList(ByteRangeSegment),
    cues: std.ArrayList(CueMarker),
};

fn trimCr(line: []const u8) []const u8 {
    var end = line.len;
    while (end > 0 and (line[end - 1] == '\r' or line[end - 1] == ' ' or line[end - 1] == '\t')) {
        end -= 1;
    }
    var start: usize = 0;
    while (start < end and (line[start] == ' ' or line[start] == '\t')) {
        start += 1;
    }
    return line[start..end];
}

fn parseUint(s: []const u8) u64 {
    var acc: u64 = 0;
    for (s) |c| {
        if (c < '0' or c > '9') break;
        acc = acc *% 10 +% @as(u64, c - '0');
    }
    return acc;
}

fn parseMilliFloat(s: []const u8) u32 {
    var int_part: u64 = 0;
    var frac_part: u64 = 0;
    var frac_div: u64 = 1;
    var in_frac = false;
    for (s) |c| {
        if (c == '.') {
            in_frac = true;
            continue;
        }
        if (c < '0' or c > '9') break;
        if (!in_frac) {
            int_part = int_part *% 10 +% @as(u64, c - '0');
        } else if (frac_div < 1000) {
            frac_part = frac_part *% 10 +% @as(u64, c - '0');
            frac_div *= 10;
        }
    }
    const scaled_frac = (frac_part * 1000) / frac_div;
    const total = int_part *% 1000 +% scaled_frac;
    return @intCast(@min(total, 0xFFFF_FFFF));
}

fn parseHex64(s_in: []const u8) u64 {
    var s = s_in;
    if (s.len >= 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X')) {
        s = s[2..];
    }
    var acc: u64 = 0;
    for (s) |c| {
        const d: u64 = switch (c) {
            '0'...'9' => c - '0',
            'a'...'f' => c - 'a' + 10,
            'A'...'F' => c - 'A' + 10,
            else => break,
        };
        acc = (acc << 4) | d;
    }
    return acc;
}

fn parseResolution(s: []const u8) struct { w: u32, h: u32 } {
    if (std.mem.indexOfScalar(u8, s, 'x')) |xpos| {
        return .{
            .w = @intCast(@min(parseUint(s[0..xpos]), 16384)),
            .h = @intCast(@min(parseUint(s[xpos + 1 ..]), 16384)),
        };
    }
    return .{ .w = 0, .h = 0 };
}

fn parseByteRange(s: []const u8, prev_end: u64) struct { len: u64, off: u64 } {
    if (std.mem.indexOfScalar(u8, s, '@')) |at_pos| {
        const len = parseUint(s[0..at_pos]);
        const off = parseUint(s[at_pos + 1 ..]);
        return .{ .len = len, .off = off };
    }
    return .{ .len = parseUint(s), .off = prev_end };
}

const AttrIter = struct {
    rest: []const u8,

    fn next(self: *AttrIter) ?struct { key: []const u8, val: []const u8 } {
        while (self.rest.len > 0 and (self.rest[0] == ',' or self.rest[0] == ' ')) {
            self.rest = self.rest[1..];
        }
        if (self.rest.len == 0) return null;

        const eq = std.mem.indexOfScalar(u8, self.rest, '=') orelse return null;
        const key = self.rest[0..eq];
        var vrest = self.rest[eq + 1 ..];
        if (vrest.len > 0 and vrest[0] == '"') {
            vrest = vrest[1..];
            const close = std.mem.indexOfScalar(u8, vrest, '"') orelse vrest.len;
            const val = vrest[0..close];
            self.rest = if (close < vrest.len) vrest[close + 1 ..] else vrest[vrest.len..];
            return .{ .key = key, .val = val };
        } else {
            const comma = std.mem.indexOfScalar(u8, vrest, ',') orelse vrest.len;
            const val = vrest[0..comma];
            self.rest = if (comma < vrest.len) vrest[comma + 1 ..] else vrest[vrest.len..];
            return .{ .key = key, .val = val };
        }
    }
};

pub fn parseMasterPlaylist(alloc: std.mem.Allocator, text: []const u8) !MasterPlaylist {
    var mp = MasterPlaylist{
        .version = 1,
        .independent_segments = false,
        .tags = .empty,
        .renditions = .empty,
        .variants = .empty,
    };

    var pending_variant: ?StreamVariant = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var line_num: u32 = 0;

    while (lines.next()) |raw_line| {
        line_num +%= 1;
        const line = trimCr(raw_line);
        if (line.len == 0) continue;

        if (line[0] != '#') {
            if (pending_variant) |*v| {
                v.uri = line;
                try mp.variants.append(alloc, v.*);
                pending_variant = null;
            }
            continue;
        }

        if (std.mem.eql(u8, line, "#EXTM3U")) {
            try mp.tags.append(alloc, .{ .kind = .extm3u, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-VERSION:")) {
            mp.version = @intCast(parseUint(line["#EXT-X-VERSION:".len..]));
            try mp.tags.append(alloc, .{ .kind = .version, .line_num = line_num, .raw = line });
        } else if (std.mem.eql(u8, line, "#EXT-X-INDEPENDENT-SEGMENTS")) {
            mp.independent_segments = true;
            try mp.tags.append(alloc, .{ .kind = .independent_segments, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-MEDIA:")) {
            const attrs_str = line["#EXT-X-MEDIA:".len..];
            try mp.tags.append(alloc, .{ .kind = .media_rendition, .line_num = line_num, .raw = attrs_str });
            var rend = MediaRendition{
                .kind = "",
                .group_id = "",
                .name = "",
                .language = "",
                .is_default = false,
                .autoselect = false,
            };
            var it = AttrIter{ .rest = attrs_str };
            while (it.next()) |kv| {
                if (std.mem.eql(u8, kv.key, "TYPE")) rend.kind = kv.val
                else if (std.mem.eql(u8, kv.key, "GROUP-ID")) rend.group_id = kv.val
                else if (std.mem.eql(u8, kv.key, "NAME")) rend.name = kv.val
                else if (std.mem.eql(u8, kv.key, "LANGUAGE")) rend.language = kv.val
                else if (std.mem.eql(u8, kv.key, "DEFAULT")) rend.is_default = std.mem.eql(u8, kv.val, "YES")
                else if (std.mem.eql(u8, kv.key, "AUTOSELECT")) rend.autoselect = std.mem.eql(u8, kv.val, "YES");
            }
            try mp.renditions.append(alloc, rend);
        } else if (std.mem.startsWith(u8, line, "#EXT-X-STREAM-INF:")) {
            const attrs_str = line["#EXT-X-STREAM-INF:".len..];
            try mp.tags.append(alloc, .{ .kind = .stream_inf, .line_num = line_num, .raw = attrs_str });
            var v = StreamVariant{
                .bandwidth = 0,
                .avg_bandwidth = 0,
                .width = 0,
                .height = 0,
                .frame_rate_milli = 0,
                .codecs = "",
                .audio_group = "",
                .uri = "",
            };
            var it = AttrIter{ .rest = attrs_str };
            while (it.next()) |kv| {
                if (std.mem.eql(u8, kv.key, "BANDWIDTH")) v.bandwidth = parseUint(kv.val)
                else if (std.mem.eql(u8, kv.key, "AVERAGE-BANDWIDTH")) v.avg_bandwidth = parseUint(kv.val)
                else if (std.mem.eql(u8, kv.key, "RESOLUTION")) {
                    const r = parseResolution(kv.val);
                    v.width = r.w;
                    v.height = r.h;
                } else if (std.mem.eql(u8, kv.key, "FRAME-RATE")) v.frame_rate_milli = parseMilliFloat(kv.val)
                else if (std.mem.eql(u8, kv.key, "CODECS")) v.codecs = kv.val
                else if (std.mem.eql(u8, kv.key, "AUDIO")) v.audio_group = kv.val;
            }
            if (v.avg_bandwidth == 0) v.avg_bandwidth = v.bandwidth;
            pending_variant = v;
        }
    }
    return mp;
}

pub fn parseMediaPlaylist(alloc: std.mem.Allocator, text: []const u8) !MediaPlaylist {
    var pl = MediaPlaylist{
        .version = 1,
        .target_duration_ms = 0,
        .media_sequence = 0,
        .discontinuity_seq = 0,
        .is_vod = false,
        .has_endlist = false,
        .tags = .empty,
        .keys = .empty,
        .segments = .empty,
        .cues = .empty,
    };

    var cur_key_idx: u16 = 0;
    var cur_map_idx: u16 = 0;
    var map_counter: u16 = 0;
    var pending_dur_ms: u32 = 0;
    var pending_br_len: u64 = 0;
    var pending_br_off: u64 = 0;
    var has_br = false;
    var prev_br_end: u64 = 0;
    var pending_discont = false;
    var pending_cue = false;

    var lines = std.mem.splitScalar(u8, text, '\n');
    var line_num: u32 = 0;

    while (lines.next()) |raw_line| {
        line_num +%= 1;
        const line = trimCr(raw_line);
        if (line.len == 0) continue;

        if (line[0] != '#') {
            try pl.segments.append(alloc, .{
                .uri = line,
                .duration_ms = pending_dur_ms,
                .byte_len = if (has_br) pending_br_len else 0,
                .byte_off = if (has_br) pending_br_off else 0,
                .key_idx = cur_key_idx,
                .map_idx = cur_map_idx,
                .discontinuity = pending_discont,
                .has_cue_marker = pending_cue,
            });
            if (has_br) {
                prev_br_end = pending_br_off +% pending_br_len;
            }
            pending_dur_ms = 0;
            has_br = false;
            pending_discont = false;
            pending_cue = false;
            continue;
        }

        if (std.mem.eql(u8, line, "#EXTM3U")) {
            try pl.tags.append(alloc, .{ .kind = .extm3u, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-VERSION:")) {
            pl.version = @intCast(parseUint(line["#EXT-X-VERSION:".len..]));
            try pl.tags.append(alloc, .{ .kind = .version, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-TARGETDURATION:")) {
            pl.target_duration_ms = @intCast(parseUint(line["#EXT-X-TARGETDURATION:".len..]) *% 1000);
            try pl.tags.append(alloc, .{ .kind = .target_duration, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-MEDIA-SEQUENCE:")) {
            pl.media_sequence = parseUint(line["#EXT-X-MEDIA-SEQUENCE:".len..]);
            try pl.tags.append(alloc, .{ .kind = .media_sequence, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-DISCONTINUITY-SEQUENCE:")) {
            pl.discontinuity_seq = parseUint(line["#EXT-X-DISCONTINUITY-SEQUENCE:".len..]);
            try pl.tags.append(alloc, .{ .kind = .discontinuity_seq, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-PLAYLIST-TYPE:")) {
            const pt = line["#EXT-X-PLAYLIST-TYPE:".len..];
            pl.is_vod = std.mem.eql(u8, pt, "VOD");
            try pl.tags.append(alloc, .{ .kind = .playlist_type, .line_num = line_num, .raw = pt });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-KEY:")) {
            const attrs_str = line["#EXT-X-KEY:".len..];
            try pl.tags.append(alloc, .{ .kind = .key_drm, .line_num = line_num, .raw = attrs_str });
            var ki = KeyInfo{ .method = .none, .uri = "", .iv_hi = 0, .iv_lo = 0 };
            var it = AttrIter{ .rest = attrs_str };
            while (it.next()) |kv| {
                if (std.mem.eql(u8, kv.key, "METHOD")) {
                    if (std.mem.eql(u8, kv.val, "AES-128")) ki.method = .aes_128
                    else if (std.mem.eql(u8, kv.val, "SAMPLE-AES")) ki.method = .sample_aes;
                } else if (std.mem.eql(u8, kv.key, "URI")) {
                    ki.uri = kv.val;
                } else if (std.mem.eql(u8, kv.key, "IV")) {
                    ki.iv_lo = parseHex64(kv.val);
                    ki.iv_hi = kv.val.len;
                }
            }
            try pl.keys.append(alloc, ki);
            cur_key_idx = @intCast(pl.keys.items.len);
        } else if (std.mem.startsWith(u8, line, "#EXT-X-MAP:")) {
            const attrs_str = line["#EXT-X-MAP:".len..];
            try pl.tags.append(alloc, .{ .kind = .map_init, .line_num = line_num, .raw = attrs_str });
            map_counter +%= 1;
            cur_map_idx = map_counter;
        } else if (std.mem.startsWith(u8, line, "#EXTINF:")) {
            const body = line["#EXTINF:".len..];
            const comma = std.mem.indexOfScalar(u8, body, ',') orelse body.len;
            pending_dur_ms = parseMilliFloat(body[0..comma]);
            try pl.tags.append(alloc, .{ .kind = .extinf, .line_num = line_num, .raw = body });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-BYTERANGE:")) {
            const body = line["#EXT-X-BYTERANGE:".len..];
            const br = parseByteRange(body, prev_br_end);
            pending_br_len = br.len;
            pending_br_off = br.off;
            has_br = true;
            try pl.tags.append(alloc, .{ .kind = .byterange, .line_num = line_num, .raw = body });
        } else if (std.mem.eql(u8, line, "#EXT-X-DISCONTINUITY")) {
            pending_discont = true;
            try pl.tags.append(alloc, .{ .kind = .discontinuity, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-PROGRAM-DATE-TIME:")) {
            try pl.tags.append(alloc, .{ .kind = .program_date_time, .line_num = line_num, .raw = line });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-DATERANGE:")) {
            const attrs_str = line["#EXT-X-DATERANGE:".len..];
            try pl.tags.append(alloc, .{ .kind = .daterange, .line_num = line_num, .raw = attrs_str });
            var planned_ms: u32 = 0;
            var scte_tag: u64 = 0;
            var it = AttrIter{ .rest = attrs_str };
            while (it.next()) |kv| {
                if (std.mem.eql(u8, kv.key, "PLANNED-DURATION")) {
                    planned_ms = parseMilliFloat(kv.val);
                } else if (std.mem.eql(u8, kv.key, "SCTE35-OUT") or std.mem.eql(u8, kv.key, "SCTE35-CMD")) {
                    scte_tag = parseHex64(kv.val);
                }
            }
            pending_cue = true;
            try pl.cues.append(alloc, .{
                .segment_idx = @intCast(pl.segments.items.len),
                .is_cue_out = true,
                .planned_dur_ms = planned_ms,
                .scte35_tag = scte_tag,
            });
        } else if (std.mem.startsWith(u8, line, "#EXT-X-CUE-OUT")) {
            pending_cue = true;
            try pl.tags.append(alloc, .{ .kind = .cue_out, .line_num = line_num, .raw = line });
        } else if (std.mem.eql(u8, line, "#EXT-X-CUE-IN")) {
            pending_cue = true;
            try pl.tags.append(alloc, .{ .kind = .cue_in, .line_num = line_num, .raw = line });
            try pl.cues.append(alloc, .{
                .segment_idx = @intCast(pl.segments.items.len),
                .is_cue_out = false,
                .planned_dur_ms = 0,
                .scte35_tag = 0,
            });
        } else if (std.mem.eql(u8, line, "#EXT-X-ENDLIST")) {
            pl.has_endlist = true;
            try pl.tags.append(alloc, .{ .kind = .endlist, .line_num = line_num, .raw = line });
        }
    }

    return pl;
}
