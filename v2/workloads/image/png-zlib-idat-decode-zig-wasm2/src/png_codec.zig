const std = @import("std");
const flate = std.compress.flate;
const Crc32 = std.hash.Crc32;
const types = @import("png_types.zig");
const filter = @import("filter.zig");
const adam7 = @import("adam7.zig");

pub const DecodeStats = struct {
    width: u32,
    height: u32,
    idat_chunks: u32,
    inflated_bytes: usize,
    filter_counts: [5]u32,
};

pub const DecodeError = error{
    InvalidSignature,
    TruncatedChunk,
    BadChunkCrc,
    MissingIhdr,
    InvalidIhdr,
    MissingIdat,
    MissingIend,
    BufferTooSmall,
    DecompressFailed,
    InvalidFilter,
    UnsupportedFormat,
};

pub const Workspace = struct {
    idat_stream: [65536]u8,
    inflated: [65536]u8,
    flate_window: [flate.max_window_len]u8,
    compress_buf: [flate.max_window_len]u8,
    compress_state: flate.Compress,
    raw_scanlines: [65536]u8,
    filter_scratch: [4096]u8,
};

fn computeChunkCrc(chunk_type_bytes: []const u8, payload: []const u8) u32 {
    var crc = Crc32.init();
    crc.update(chunk_type_bytes);
    crc.update(payload);
    return crc.final();
}

fn appendChunk(out: []u8, pos: *usize, chunk_type: [4]u8, payload: []const u8) !void {
    const need = 12 + payload.len;
    if (pos.* + need > out.len) return error.BufferTooSmall;
    types.writeBe32(out[pos.* .. pos.* + 4], @intCast(payload.len));
    @memcpy(out[pos.* + 4 .. pos.* + 8], &chunk_type);
    if (payload.len > 0) {
        @memcpy(out[pos.* + 8 .. pos.* + 8 + payload.len], payload);
    }
    const crc = computeChunkCrc(&chunk_type, payload);
    types.writeBe32(out[pos.* + 8 + payload.len .. pos.* + 12 + payload.len], crc);
    pos.* += need;
}

/// Encode pixel rows into a spec-compliant PNG stream (with multi-IDAT splitting and adaptive filtering).
pub fn encodePng(
    ws: *Workspace,
    pixels: []const u8,
    width: u32,
    height: u32,
    bit_depth: u8,
    color_type: types.ColorType,
    interlace: types.InterlaceMethod,
    palette: ?[]const u8,
    trns: ?[]const u8,
    out_png: []u8,
) !usize {
    const ihdr = types.Ihdr{
        .width = width,
        .height = height,
        .bit_depth = bit_depth,
        .color_type = color_type,
        .compression = 0,
        .filter_method = 0,
        .interlace = interlace,
    };
    const bpp = ihdr.bytesPerPixelFilter();
    var raw_len: usize = 0;

    if (interlace == .none) {
        const stride = ihdr.scanlineBytes(width);
        var prev_row: ?[]const u8 = null;
        for (0..height) |y| {
            const src_row = pixels[y * stride .. (y + 1) * stride];
            if (raw_len + 1 + stride > ws.raw_scanlines.len) return error.BufferTooSmall;
            _ = filter.filterScanlineAdaptive(
                bpp,
                src_row,
                prev_row,
                ws.raw_scanlines[raw_len .. raw_len + 1 + stride],
                &ws.filter_scratch,
            );
            raw_len += 1 + stride;
            prev_row = src_row;
        }
    } else {
        // Gather Adam7 passes from packed full-image pixels (byte-aligned depths)
        const px_bytes = bpp;
        const full_stride = @as(usize, width) * px_bytes;
        for (adam7.ADAM7_PASSES) |pass| {
            const dims = adam7.passDims(pass, width, height);
            if (dims.w == 0 or dims.h == 0) continue;
            const pass_stride = ihdr.scanlineBytes(dims.w);
            var prev_buf: [1024]u8 = undefined;
            var curr_buf: [1024]u8 = undefined;
            var has_prev = false;
            for (0..dims.h) |py| {
                const sy = pass.y_start + @as(u32, @intCast(py)) * pass.y_step;
                for (0..dims.w) |px| {
                    const sx = pass.x_start + @as(u32, @intCast(px)) * pass.x_step;
                    const src_off = @as(usize, sy) * full_stride + @as(usize, sx) * px_bytes;
                    @memcpy(curr_buf[px * px_bytes .. (px + 1) * px_bytes], pixels[src_off .. src_off + px_bytes]);
                }
                if (raw_len + 1 + pass_stride > ws.raw_scanlines.len) return error.BufferTooSmall;
                _ = filter.filterScanlineAdaptive(
                    bpp,
                    curr_buf[0..pass_stride],
                    if (has_prev) prev_buf[0..pass_stride] else null,
                    ws.raw_scanlines[raw_len .. raw_len + 1 + pass_stride],
                    &ws.filter_scratch,
                );
                raw_len += 1 + pass_stride;
                @memcpy(prev_buf[0..pass_stride], curr_buf[0..pass_stride]);
                has_prev = true;
            }
        }
    }

    // Deflate into zlib container
    var zlib_writer: std.Io.Writer = .fixed(&ws.idat_stream);
    ws.compress_state = flate.Compress.init(&zlib_writer, &ws.compress_buf, .zlib, .default) catch return error.BufferTooSmall;
    ws.compress_state.writer.writeAll(ws.raw_scanlines[0..raw_len]) catch return error.BufferTooSmall;
    ws.compress_state.finish() catch return error.BufferTooSmall;
    const zlib_len = zlib_writer.end;

    // Emit PNG signature + chunks
    if (out_png.len < 8) return error.BufferTooSmall;
    @memcpy(out_png[0..8], &types.PNG_SIGNATURE);
    var pos: usize = 8;

    var ihdr_buf: [13]u8 = undefined;
    types.writeBe32(ihdr_buf[0..4], width);
    types.writeBe32(ihdr_buf[4..8], height);
    ihdr_buf[8] = bit_depth;
    ihdr_buf[9] = @intFromEnum(color_type);
    ihdr_buf[10] = 0;
    ihdr_buf[11] = 0;
    ihdr_buf[12] = @intFromEnum(interlace);
    try appendChunk(out_png, &pos, .{ 'I', 'H', 'D', 'R' }, &ihdr_buf);

    if (palette) |pal| {
        try appendChunk(out_png, &pos, .{ 'P', 'L', 'T', 'E' }, pal);
    }
    if (trns) |tr| {
        try appendChunk(out_png, &pos, .{ 't', 'R', 'N', 'S' }, tr);
    }

    // Split compressed zlib stream into <= 2048-byte IDAT chunks to exercise multi-chunk IDAT decoding
    const max_idat: usize = 2048;
    var off: usize = 0;
    while (off < zlib_len) {
        const end = @min(off + max_idat, zlib_len);
        try appendChunk(out_png, &pos, .{ 'I', 'D', 'A', 'T' }, ws.idat_stream[off..end]);
        off = end;
    }

    try appendChunk(out_png, &pos, .{ 'I', 'E', 'N', 'D' }, &.{});
    return pos;
}

fn unpackPixelToRgba(
    ihdr: types.Ihdr,
    row: []const u8,
    x: u32,
    palette: []const u8,
    palette_entries: usize,
    trns: []const u8,
    out_rgba: *[4]u8,
) void {
    const xu: usize = @intCast(x);
    switch (ihdr.color_type) {
        .grayscale => {
            const g: u8 = switch (ihdr.bit_depth) {
                1 => if (((row[xu >> 3] >> @intCast(7 - (xu & 7))) & 1) != 0) 255 else 0,
                4 => blk: {
                    const nib = if ((xu & 1) == 0) (row[xu >> 1] >> 4) else (row[xu >> 1] & 0x0F);
                    break :blk nib * 17;
                },
                8 => row[xu],
                16 => row[xu * 2],
                else => 0,
            };
            out_rgba.* = .{ g, g, g, 255 };
        },
        .rgb => {
            if (ihdr.bit_depth == 8) {
                out_rgba.* = .{ row[xu * 3], row[xu * 3 + 1], row[xu * 3 + 2], 255 };
            } else {
                out_rgba.* = .{ row[xu * 6], row[xu * 6 + 2], row[xu * 6 + 4], 255 };
            }
        },
        .indexed => {
            const idx: usize = switch (ihdr.bit_depth) {
                1 => (row[xu >> 3] >> @intCast(7 - (xu & 7))) & 1,
                2 => (row[xu >> 2] >> @intCast(6 - 2 * (xu & 3))) & 3,
                4 => if ((xu & 1) == 0) (row[xu >> 1] >> 4) else (row[xu >> 1] & 0x0F),
                8 => row[xu],
                else => 0,
            };
            if (idx < palette_entries) {
                const a: u8 = if (idx < trns.len) trns[idx] else 255;
                out_rgba.* = .{ palette[idx * 3], palette[idx * 3 + 1], palette[idx * 3 + 2], a };
            } else {
                out_rgba.* = .{ 0, 0, 0, 255 };
            }
        },
        .grayscale_alpha => {
            if (ihdr.bit_depth == 8) {
                const g = row[xu * 2];
                const a = row[xu * 2 + 1];
                out_rgba.* = .{ g, g, g, a };
            } else {
                const g = row[xu * 4];
                const a = row[xu * 4 + 2];
                out_rgba.* = .{ g, g, g, a };
            }
        },
        .rgba => {
            if (ihdr.bit_depth == 8) {
                out_rgba.* = .{ row[xu * 4], row[xu * 4 + 1], row[xu * 4 + 2], row[xu * 4 + 3] };
            } else {
                out_rgba.* = .{ row[xu * 8], row[xu * 8 + 2], row[xu * 8 + 4], row[xu * 8 + 6] };
            }
        },
    }
}

/// Parse PNG chunks, verify CRCs, inflate zlib IDAT stream, reverse scanline filters, and unpack to RGBA8.
pub fn decodePngToRgba8(
    ws: *Workspace,
    png_bytes: []const u8,
    rgba_out: []u8,
) DecodeError!DecodeStats {
    if (png_bytes.len < 8 or !std.mem.eql(u8, png_bytes[0..8], &types.PNG_SIGNATURE)) {
        return error.InvalidSignature;
    }

    var pos: usize = 8;
    var ihdr_opt: ?types.Ihdr = null;
    var palette: [256 * 3]u8 = undefined;
    var palette_entries: usize = 0;
    var trns: [256]u8 = undefined;
    var trns_len: usize = 0;
    var idat_len: usize = 0;
    var idat_chunks: u32 = 0;
    var saw_iend = false;

    while (pos + 12 <= png_bytes.len) {
        const chunk_len = types.readBe32(png_bytes[pos .. pos + 4]);
        const chunk_type = types.readBe32(png_bytes[pos + 4 .. pos + 8]);
        const data_start = pos + 8;
        const data_end = data_start + @as(usize, chunk_len);
        if (data_end + 4 > png_bytes.len) return error.TruncatedChunk;

        const payload = png_bytes[data_start..data_end];
        const expected_crc = types.readBe32(png_bytes[data_end .. data_end + 4]);
        const actual_crc = computeChunkCrc(png_bytes[pos + 4 .. pos + 8], payload);
        if (expected_crc != actual_crc) return error.BadChunkCrc;

        switch (chunk_type) {
            types.CHUNK_IHDR => {
                if (payload.len != 13) return error.InvalidIhdr;
                const ct = types.ColorType.fromU8(payload[9]) orelse return error.InvalidIhdr;
                const im: types.InterlaceMethod = switch (payload[12]) {
                    0 => .none,
                    1 => .adam7,
                    else => return error.InvalidIhdr,
                };
                if (payload[10] != 0 or payload[11] != 0) return error.InvalidIhdr;
                ihdr_opt = .{
                    .width = types.readBe32(payload[0..4]),
                    .height = types.readBe32(payload[4..8]),
                    .bit_depth = payload[8],
                    .color_type = ct,
                    .compression = payload[10],
                    .filter_method = payload[11],
                    .interlace = im,
                };
            },
            types.CHUNK_PLTE => {
                if (payload.len % 3 != 0 or payload.len > palette.len) return error.InvalidIhdr;
                @memcpy(palette[0..payload.len], payload);
                palette_entries = payload.len / 3;
            },
            types.CHUNK_TRNS => {
                const copy_n = @min(payload.len, trns.len);
                @memcpy(trns[0..copy_n], payload[0..copy_n]);
                trns_len = copy_n;
            },
            types.CHUNK_IDAT => {
                if (idat_len + payload.len > ws.idat_stream.len) return error.BufferTooSmall;
                @memcpy(ws.idat_stream[idat_len .. idat_len + payload.len], payload);
                idat_len += payload.len;
                idat_chunks += 1;
            },
            types.CHUNK_IEND => {
                saw_iend = true;
                pos = data_end + 4;
                break;
            },
            else => {},
        }
        pos = data_end + 4;
    }

    const ihdr = ihdr_opt orelse return error.MissingIhdr;
    if (idat_chunks == 0) return error.MissingIdat;
    if (!saw_iend) return error.MissingIend;
    if (@as(usize, ihdr.width) * @as(usize, ihdr.height) * 4 > rgba_out.len) return error.BufferTooSmall;

    // Inflate zlib IDAT stream using sliding 32KB LZ77 window + canonical Huffman
    var in_reader: std.Io.Reader = .fixed(ws.idat_stream[0..idat_len]);
    var out_writer: std.Io.Writer = .fixed(&ws.inflated);
    var decompress: flate.Decompress = .init(&in_reader, .zlib, &ws.flate_window);
    const inflated_bytes = decompress.reader.streamRemaining(&out_writer) catch return error.DecompressFailed;

    var filter_counts = [5]u32{ 0, 0, 0, 0, 0 };
    const bpp = ihdr.bytesPerPixelFilter();
    var inf_pos: usize = 0;

    if (ihdr.interlace == .none) {
        const stride = ihdr.scanlineBytes(ihdr.width);
        var prev_row: ?[]const u8 = null;
        for (0..ihdr.height) |y| {
            if (inf_pos + 1 + stride > inflated_bytes) return error.DecompressFailed;
            const ft_raw = ws.inflated[inf_pos];
            if (ft_raw > 4) return error.InvalidFilter;
            const ft: types.FilterType = @enumFromInt(ft_raw);
            filter_counts[ft_raw] += 1;

            const row = ws.inflated[inf_pos + 1 .. inf_pos + 1 + stride];
            filter.unfilterScanline(ft, bpp, row, prev_row);
            inf_pos += 1 + stride;
            prev_row = row;

            for (0..ihdr.width) |x| {
                var px: [4]u8 = undefined;
                unpackPixelToRgba(ihdr, row, @intCast(x), &palette, palette_entries, trns[0..trns_len], &px);
                const dst = (y * @as(usize, ihdr.width) + x) * 4;
                @memcpy(rgba_out[dst .. dst + 4], &px);
            }
        }
    } else {
        for (adam7.ADAM7_PASSES) |pass| {
            const dims = adam7.passDims(pass, ihdr.width, ihdr.height);
            if (dims.w == 0 or dims.h == 0) continue;
            const stride = ihdr.scanlineBytes(dims.w);
            var prev_row: ?[]const u8 = null;
            for (0..dims.h) |py| {
                if (inf_pos + 1 + stride > inflated_bytes) return error.DecompressFailed;
                const ft_raw = ws.inflated[inf_pos];
                if (ft_raw > 4) return error.InvalidFilter;
                const ft: types.FilterType = @enumFromInt(ft_raw);
                filter_counts[ft_raw] += 1;

                const row = ws.inflated[inf_pos + 1 .. inf_pos + 1 + stride];
                filter.unfilterScanline(ft, bpp, row, prev_row);
                inf_pos += 1 + stride;
                prev_row = row;

                const sy = pass.y_start + @as(u32, @intCast(py)) * pass.y_step;
                for (0..dims.w) |px_i| {
                    const sx = pass.x_start + @as(u32, @intCast(px_i)) * pass.x_step;
                    var px: [4]u8 = undefined;
                    unpackPixelToRgba(ihdr, row, @intCast(px_i), &palette, palette_entries, trns[0..trns_len], &px);
                    const dst = (@as(usize, sy) * @as(usize, ihdr.width) + @as(usize, sx)) * 4;
                    @memcpy(rgba_out[dst .. dst + 4], &px);
                }
            }
        }
    }

    return .{
        .width = ihdr.width,
        .height = ihdr.height,
        .idat_chunks = idat_chunks,
        .inflated_bytes = inflated_bytes,
        .filter_counts = filter_counts,
    };
}
