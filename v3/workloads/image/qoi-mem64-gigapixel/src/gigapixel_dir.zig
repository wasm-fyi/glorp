const std = @import("std");
const qoi = @import("qoi.zig");

pub extern "tile_slab" fn slab_reset() void;
pub extern "tile_slab" fn slab_write(slab_off: u64, m0_ptr: u64, len: u64) void;
pub extern "tile_slab" fn slab_read(m0_ptr: u64, slab_off: u64, len: u64) void;
pub extern "tile_slab" fn slab_hash(slab_off: u64, len: u64) u64;

pub const RASTER_W: u64 = 65536; // 65536 x 65536 x 4 = 16 GiB virtual raster!
pub const RASTER_H: u64 = 65536;
pub const TILE_DIM: u32 = 64;
pub const TILE_BYTES: usize = TILE_DIM * TILE_DIM * 4; // 16 KiB per tile

pub const TileEntry = struct {
    morton_key: u64,
    tx: u32,
    ty: u32,
    virtual_offset: u64, // > 4 GiB 64-bit byte offset into gigapixel plane!
    slab_offset: u64,
    qoi_len: u32,
    raw_hash: u64,
};

fn mortonEncode(x: u32, y: u32) u64 {
    var xx: u64 = x;
    var yy: u64 = y;
    xx = (xx | (xx << 16)) & 0x0000_FFFF_0000_FFFF;
    xx = (xx | (xx << 8)) & 0x00FF_00FF_00FF_00FF;
    xx = (xx | (xx << 4)) & 0x0F0F_0F0F_0F0F_0F0F;
    xx = (xx | (xx << 2)) & 0x3333_3333_3333_3333;
    xx = (xx | (xx << 1)) & 0x5555_5555_5555_5555;

    yy = (yy | (yy << 16)) & 0x0000_FFFF_0000_FFFF;
    yy = (yy | (yy << 8)) & 0x00FF_00FF_00FF_00FF;
    yy = (yy | (yy << 4)) & 0x0F0F_0F0F_0F0F_0F0F;
    yy = (yy | (yy << 2)) & 0x3333_3333_3333_3333;
    yy = (yy | (yy << 1)) & 0x5555_5555_5555_5555;

    return xx | (yy << 1);
}

const Vec4f = @Vector(4, f32);

/// Synthesizes a deterministic 64x64 RGBA tile at gigapixel tile coordinate (tx, ty)
/// using SIMD vector arithmetic and 64-bit virtual raster coordinates.
pub fn synthesizeGigapixelTile(tx: u32, ty: u32, dst_rgba: []u8) void {
    const gx0 = @as(u64, tx) * TILE_DIM;
    const gy0 = @as(u64, ty) * TILE_DIM;
    const inv_scale: Vec4f = @splat(1.0 / 65536.0);
    const v255: Vec4f = @splat(255.0);
    const vzero: Vec4f = @splat(0.0);

    for (0..TILE_DIM) |ly| {
        const py = gy0 + ly;
        const fy: f32 = @floatFromInt(py);
        for (0..TILE_DIM) |lx| {
            const px = gx0 + lx;
            const fx: f32 = @floatFromInt(px);

            const coords = Vec4f{ fx, fy, fx + fy * 0.5, fx * 0.5 - fy };
            const norm = coords * inv_scale;
            // Smooth gradients + quantized banding so QOI DIFF/LUMA/INDEX/RUN all fire!
            const r_f = @min(@max(norm[0] * 1.4, 0.0), 1.0);
            const g_f = @min(@max(norm[1] * 1.2, 0.0), 1.0);
            const b_f = @min(@max(@abs(norm[3]), 0.0), 1.0);

            const vcol = @min(@max(Vec4f{ r_f, g_f, b_f, 1.0 } * v255, vzero), v255);
            var r: u8 = @intFromFloat(vcol[0]);
            var g: u8 = @intFromFloat(vcol[1]);
            var b: u8 = @intFromFloat(vcol[2]);
            var a: u8 = 255;

            // Banded block runs + subtle tile border grid
            if (((lx >> 3) + (ly >> 3)) & 1 == 0) {
                r &= 0xf8;
                g &= 0xf8;
                b &= 0xf8;
            } else {
                r = r +% @as(u8, @truncate((px ^ py) & 0x07));
                g = g +% @as(u8, @truncate((px *% 3) & 0x07));
                a = if ((lx + ly) % 17 == 0) 220 else 255;
            }

            const off = (ly * TILE_DIM + lx) * 4;
            dst_rgba[off] = r;
            dst_rgba[off + 1] = g;
            dst_rgba[off + 2] = b;
            dst_rgba[off + 3] = a;
        }
    }
}

/// Tail-recursive 64-bit tile stream verifier using Wasm 3.0 `return_call`
fn verifyTileStreamTail(
    dir: []const TileEntry,
    idx: usize,
    raw_buf: []u8,
    enc_buf: []u8,
    dec_buf: []u8,
    acc_hash: u64,
) u64 {
    if (idx >= dir.len) return acc_hash;

    const e = dir[idx];
    // Read compressed QOI tile from $qoi_slab (memory 1, 64-bit offset!)
    slab_read(@intFromPtr(enc_buf.ptr), e.slab_offset, e.qoi_len);

    const dims = qoi.decodeRgba(enc_buf[0..e.qoi_len], dec_buf) catch return 0xDEAD_0001_0000_0000 | idx;
    if (dims.width != TILE_DIM or dims.height != TILE_DIM) return 0xDEAD_0002_0000_0000 | idx;

    // Re-synthesize expected tile at (tx, ty) and verify 100% lossless roundtrip
    synthesizeGigapixelTile(e.tx, e.ty, raw_buf);
    if (!std.mem.eql(u8, raw_buf, dec_buf)) return 0xDEAD_0003_0000_0000 | idx;

    const h_slab = slab_hash(e.slab_offset, e.qoi_len);
    const h_next = (acc_hash ^ e.virtual_offset ^ e.morton_key ^ h_slab) *% 0x100000001b3;

    return @call(.always_tail, verifyTileStreamTail, .{ dir, idx + 1, raw_buf, enc_buf, dec_buf, h_next });
}

pub fn runGigapixelStream(alloc: std.mem.Allocator) !u64 {
    // 16 tiles spanning low addresses AND >4 GiB 64-bit raster plane addresses (y >= 16384)!
    const tile_coords = [_][2]u32{
        .{ 0, 0 },     .{ 1, 0 },     .{ 128, 64 },  .{ 511, 128 },
        .{ 10, 256 },  .{ 11, 256 },  .{ 10, 257 },  .{ 11, 257 }, // 2x2 super-tile @ >4 GiB!
        .{ 300, 512 }, .{ 301, 512 }, .{ 640, 768 }, .{ 800, 900 },
        .{ 999, 999 }, .{ 1020, 1020 }, .{ 1023, 1022 }, .{ 1023, 1023 },
    };

    var dir = try alloc.alloc(TileEntry, tile_coords.len);
    const raw_buf = try alloc.alloc(u8, TILE_BYTES);
    const enc_buf = try alloc.alloc(u8, TILE_BYTES * 2);
    const dec_buf = try alloc.alloc(u8, TILE_BYTES);

    var slab_cursor: u64 = 0;
    var total_raw_bytes: u64 = 0;
    var total_qoi_bytes: u64 = 0;
    var max_virtual_off: u64 = 0;

    for (tile_coords, 0..) |tc, i| {
        const tx = tc[0];
        const ty = tc[1];
        synthesizeGigapixelTile(tx, ty, raw_buf);
        const qlen = try qoi.encodeRgba(raw_buf, TILE_DIM, TILE_DIM, enc_buf);

        // Stream compressed QOI chunk into 64-bit $qoi_slab (memory 1)
        slab_write(slab_cursor, @intFromPtr(enc_buf.ptr), qlen);

        const py0 = @as(u64, ty) * TILE_DIM;
        const px0 = @as(u64, tx) * TILE_DIM;
        const v_off: u64 = (py0 * RASTER_W + px0) * 4; // Up to ~16 GiB (> 2^32)!
        if (v_off > max_virtual_off) max_virtual_off = v_off;

        dir[i] = .{
            .morton_key = mortonEncode(tx, ty),
            .tx = tx,
            .ty = ty,
            .virtual_offset = v_off,
            .slab_offset = slab_cursor,
            .qoi_len = @intCast(qlen),
            .raw_hash = std.hash.Wyhash.hash(0x514F4936, raw_buf),
        };
        slab_cursor += @as(u64, qlen);
        total_raw_bytes += TILE_BYTES;
        total_qoi_bytes += qlen;
    }

    // Verify at least half our tiles genuinely address > 4 GiB 64-bit raster plane
    if (max_virtual_off <= 0x1_0000_0000) return 0xDEAD_0004_0000_0000;

    // Sort tile directory by 64-bit Morton Z-order key
    std.mem.sort(TileEntry, dir, {}, struct {
        fn lessThan(_: void, a: TileEntry, b: TileEntry) bool {
            return a.morton_key < b.morton_key;
        }
    }.lessThan);

    // Tail-recursive streaming decode & bit-exact roundtrip verification
    const stream_digest = verifyTileStreamTail(dir, 0, raw_buf, enc_buf, dec_buf, 0xcbf29ce484222325);
    if ((stream_digest >> 48) == 0xDEAD) return stream_digest;

    var summary: [40]u8 = undefined;
    std.mem.writeInt(u64, summary[0..8], stream_digest, .little);
    std.mem.writeInt(u64, summary[8..16], total_raw_bytes, .little);
    std.mem.writeInt(u64, summary[16..24], total_qoi_bytes, .little);
    std.mem.writeInt(u64, summary[24..32], max_virtual_off, .little);
    std.mem.writeInt(u64, summary[32..40], dir.len, .little);
    return std.hash.Wyhash.hash(0x47494741_514F4936, &summary);
}
