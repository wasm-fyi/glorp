const std = @import("std");

pub const QOI_MAGIC: [4]u8 = .{ 'q', 'o', 'i', 'f' };
pub const QOI_END_MARKER: [8]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 1 };

const QOI_OP_INDEX: u8 = 0x00;
const QOI_OP_DIFF: u8 = 0x40;
const QOI_OP_LUMA: u8 = 0x80;
const QOI_OP_RUN: u8 = 0xc0;
const QOI_OP_RGB: u8 = 0xfe;
const QOI_OP_RGBA: u8 = 0xff;

const Pixel = extern struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8,
};

inline fn colorHash(p: Pixel) usize {
    return (@as(usize, p.r) * 3 +% @as(usize, p.g) * 5 +% @as(usize, p.b) * 7 +% @as(usize, p.a) * 11) & 63;
}

inline fn pixelsEqual(a: Pixel, b: Pixel) bool {
    return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a;
}

pub fn encodeRgba(rgba: []const u8, width: u32, height: u32, out: []u8) !usize {
    const num_pixels = @as(usize, width) * @as(usize, height);
    if (rgba.len != num_pixels * 4) return error.InvalidSize;
    if (out.len < 22 + num_pixels * 5) return error.BufferTooSmall;

    // 14-byte QOI header
    @memcpy(out[0..4], &QOI_MAGIC);
    std.mem.writeInt(u32, out[4..8], width, .big);
    std.mem.writeInt(u32, out[8..12], height, .big);
    out[12] = 4; // RGBA
    out[13] = 0; // sRGB

    var pos: usize = 14;
    var index: [64]Pixel = @splat(.{ .r = 0, .g = 0, .b = 0, .a = 0 });
    var prev = Pixel{ .r = 0, .g = 0, .b = 0, .a = 255 };
    var run: u8 = 0;

    for (0..num_pixels) |i| {
        const off = i * 4;
        const px = Pixel{
            .r = rgba[off],
            .g = rgba[off + 1],
            .b = rgba[off + 2],
            .a = rgba[off + 3],
        };

        if (pixelsEqual(px, prev)) {
            run += 1;
            if (run == 62 or i + 1 == num_pixels) {
                out[pos] = QOI_OP_RUN | (run - 1);
                pos += 1;
                run = 0;
            }
        } else {
            if (run > 0) {
                out[pos] = QOI_OP_RUN | (run - 1);
                pos += 1;
                run = 0;
            }

            const idx = colorHash(px);
            if (pixelsEqual(index[idx], px)) {
                out[pos] = QOI_OP_INDEX | @as(u8, @intCast(idx));
                pos += 1;
            } else {
                index[idx] = px;
                if (px.a == prev.a) {
                    const vr: i16 = @as(i16, px.r) - @as(i16, prev.r);
                    const vg: i16 = @as(i16, px.g) - @as(i16, prev.g);
                    const vb: i16 = @as(i16, px.b) - @as(i16, prev.b);
                    const dr: i8 = @truncate(vr);
                    const dg: i8 = @truncate(vg);
                    const db: i8 = @truncate(vb);
                    const vg_r: i8 = dr -% dg;
                    const vg_b: i8 = db -% dg;

                    if (dr >= -2 and dr <= 1 and dg >= -2 and dg <= 1 and db >= -2 and db <= 1) {
                        out[pos] = QOI_OP_DIFF |
                            @as(u8, @intCast(@as(u8, @bitCast(dr + 2)) << 4)) |
                            @as(u8, @intCast(@as(u8, @bitCast(dg + 2)) << 2)) |
                            @as(u8, @intCast(@as(u8, @bitCast(db + 2))));
                        pos += 1;
                    } else if (vg_r >= -8 and vg_r <= 7 and dg >= -32 and dg <= 31 and vg_b >= -8 and vg_b <= 7) {
                        out[pos] = QOI_OP_LUMA | @as(u8, @intCast(@as(u8, @bitCast(dg + 32))));
                        out[pos + 1] = @as(u8, @intCast(@as(u8, @bitCast(vg_r + 8)) << 4)) |
                            @as(u8, @intCast(@as(u8, @bitCast(vg_b + 8))));
                        pos += 2;
                    } else {
                        out[pos] = QOI_OP_RGB;
                        out[pos + 1] = px.r;
                        out[pos + 2] = px.g;
                        out[pos + 3] = px.b;
                        pos += 4;
                    }
                } else {
                    out[pos] = QOI_OP_RGBA;
                    out[pos + 1] = px.r;
                    out[pos + 2] = px.g;
                    out[pos + 3] = px.b;
                    out[pos + 4] = px.a;
                    pos += 5;
                }
            }
            prev = px;
        }
    }

    @memcpy(out[pos .. pos + 8], &QOI_END_MARKER);
    return pos + 8;
}

pub fn decodeRgba(encoded: []const u8, out_rgba: []u8) !struct { width: u32, height: u32 } {
    if (encoded.len < 22) return error.Truncated;
    if (!std.mem.eql(u8, encoded[0..4], &QOI_MAGIC)) return error.BadMagic;

    const width = std.mem.readInt(u32, encoded[4..8], .big);
    const height = std.mem.readInt(u32, encoded[8..12], .big);
    const num_pixels = @as(usize, width) * @as(usize, height);
    if (out_rgba.len < num_pixels * 4) return error.BufferTooSmall;

    var pos: usize = 14;
    const data_end = encoded.len - 8;
    var index: [64]Pixel = @splat(.{ .r = 0, .g = 0, .b = 0, .a = 0 });
    var px = Pixel{ .r = 0, .g = 0, .b = 0, .a = 255 };
    var run: usize = 0;

    for (0..num_pixels) |i| {
        if (run > 0) {
            run -= 1;
        } else if (pos < data_end) {
            const b1 = encoded[pos];
            pos += 1;
            if (b1 == QOI_OP_RGB) {
                px.r = encoded[pos];
                px.g = encoded[pos + 1];
                px.b = encoded[pos + 2];
                pos += 3;
            } else if (b1 == QOI_OP_RGBA) {
                px.r = encoded[pos];
                px.g = encoded[pos + 1];
                px.b = encoded[pos + 2];
                px.a = encoded[pos + 3];
                pos += 4;
            } else {
                const tag = b1 & 0xc0;
                if (tag == QOI_OP_INDEX) {
                    px = index[b1 & 0x3f];
                } else if (tag == QOI_OP_DIFF) {
                    const dr: i8 = @as(i8, @intCast((b1 >> 4) & 0x03)) - 2;
                    const dg: i8 = @as(i8, @intCast((b1 >> 2) & 0x03)) - 2;
                    const db: i8 = @as(i8, @intCast(b1 & 0x03)) - 2;
                    px.r = @bitCast(@as(i8, @bitCast(px.r)) +% dr);
                    px.g = @bitCast(@as(i8, @bitCast(px.g)) +% dg);
                    px.b = @bitCast(@as(i8, @bitCast(px.b)) +% db);
                } else if (tag == QOI_OP_LUMA) {
                    const b2 = encoded[pos];
                    pos += 1;
                    const dg: i8 = @as(i8, @intCast(b1 & 0x3f)) - 32;
                    const dr_dg: i8 = @as(i8, @intCast((b2 >> 4) & 0x0f)) - 8;
                    const db_dg: i8 = @as(i8, @intCast(b2 & 0x0f)) - 8;
                    px.r = @bitCast(@as(i8, @bitCast(px.r)) +% (dg +% dr_dg));
                    px.g = @bitCast(@as(i8, @bitCast(px.g)) +% dg);
                    px.b = @bitCast(@as(i8, @bitCast(px.b)) +% (dg +% db_dg));
                } else if (tag == QOI_OP_RUN) {
                    run = b1 & 0x3f;
                }
            }
            index[colorHash(px)] = px;
        }

        const off = i * 4;
        out_rgba[off] = px.r;
        out_rgba[off + 1] = px.g;
        out_rgba[off + 2] = px.b;
        out_rgba[off + 3] = px.a;
    }

    return .{ .width = width, .height = height };
}
