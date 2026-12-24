const SPAN_LEN: usize = 512;
const BYTES: usize = SPAN_LEN * 4;

var dst_rgba: [BYTES]u8 = undefined;
var src_rgba: [BYTES]u8 = undefined;
var out_rgba: [BYTES]u8 = undefined;

fn div255(x: u32) u8 {
    // Exact integer approximation for x in [0, 65025]: (x + 1 + (x >> 8)) >> 8
    const r = (x + 1 + (x >> 8)) >> 8;
    return if (r > 255) 255 else @intCast(r);
}

export fn benchmark() u32 {
    var rng: u32 = 0x4488cc00;
    for (0..SPAN_LEN) |i| {
        rng = rng *% 1664525 +% 1013904223;
        const a: u8 = @intCast(128 + ((rng >> 24) & 127));
        // Premultiplied destination RGBA8.
        dst_rgba[i * 4 + 0] = div255(@as(u32, @intCast((i * 5) & 255)) * a);
        dst_rgba[i * 4 + 1] = div255(@as(u32, @intCast((i * 11) & 255)) * a);
        dst_rgba[i * 4 + 2] = div255(@as(u32, @intCast((i * 17) & 255)) * a);
        dst_rgba[i * 4 + 3] = a;
    }

    // Composite 24 premultiplied source spans over dst using Porter-Duff source-over:
    // out = src + dst * (1 - src_a)
    for (0..24) |layer| {
        for (0..SPAN_LEN) |i| {
            rng = rng *% 1664525 +% 1013904223;
            const sa: u8 = @intCast((rng >> 24) & 255);
            const sr: u8 = div255(@as(u32, @intCast((rng >> 16) & 255)) * sa);
            const sg: u8 = div255(@as(u32, @intCast((rng >> 8) & 255)) * sa);
            const sb: u8 = div255(@as(u32, @intCast((layer * 37 + i) & 255)) * sa);
            src_rgba[i * 4 + 0] = sr;
            src_rgba[i * 4 + 1] = sg;
            src_rgba[i * 4 + 2] = sb;
            src_rgba[i * 4 + 3] = sa;
        }

        for (0..SPAN_LEN) |i| {
            const base = i * 4;
            const inv_sa: u32 = 255 - @as(u32, src_rgba[base + 3]);
            for (0..4) |ch| {
                const s: u32 = src_rgba[base + ch];
                const d: u32 = dst_rgba[base + ch];
                const blended = s + div255(d * inv_sa);
                dst_rgba[base + ch] = if (blended > 255) 255 else @intCast(blended);
            }
        }
    }

    @memcpy(out_rgba[0..BYTES], dst_rgba[0..BYTES]);
    var h: u32 = 0x811c9dc5;
    for (0..BYTES) |i| {
        h = (h *% 16777619) ^ out_rgba[i];
    }
    return h;
}
