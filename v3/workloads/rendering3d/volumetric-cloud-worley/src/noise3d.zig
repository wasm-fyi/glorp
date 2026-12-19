const std = @import("std");

extern fn lut_reset() void;
extern fn lut_upload(dst_off: i64, src_ptr: i64, len: i64) void;
extern fn lut_read_shape_u32(ix: i32, iy: i32, iz: i32) i32;
extern fn lut_read_detail_u32(ix: i32, iy: i32, iz: i32) i32;
extern fn lut_read_blue_noise(px: i32, py: i32) f32;

inline fn hash3(ix: i32, iy: i32, iz: i32, period: i32, seed: u32) u32 {
    const wx: u32 = @intCast(@mod(ix, period));
    const wy: u32 = @intCast(@mod(iy, period));
    const wz: u32 = @intCast(@mod(iz, period));
    var h: u32 = wx *% 73856093 +% wy *% 19349663 +% wz *% 83492791 +% seed *% 2654435761;
    h ^= h >> 16;
    h *%= 0x7feb352d;
    h ^= h >> 15;
    h *%= 0x846ca68b;
    h ^= h >> 16;
    return h;
}

inline fn gradDot3(h: u32, dx: f32, dy: f32, dz: f32) f32 {
    const g = h & 15;
    const u = if (g < 8) dx else dy;
    const v = if (g < 4) dy else if (g == 12 or g == 14) dx else dz;
    const s1 = if ((g & 1) == 0) u else -u;
    const s2 = if ((g & 2) == 0) v else -v;
    return s1 + s2;
}

inline fn fade(t: f32) f32 {
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

inline fn lerp(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

fn perlinTileable3D(x: f32, y: f32, z: f32, period: i32, seed: u32) f32 {
    const px = x * @as(f32, @floatFromInt(period));
    const py = y * @as(f32, @floatFromInt(period));
    const pz = z * @as(f32, @floatFromInt(period));

    const ix: i32 = @intFromFloat(@floor(px));
    const iy: i32 = @intFromFloat(@floor(py));
    const iz: i32 = @intFromFloat(@floor(pz));

    const fx = px - @as(f32, @floatFromInt(ix));
    const fy = py - @as(f32, @floatFromInt(iy));
    const fz = pz - @as(f32, @floatFromInt(iz));

    const u = fade(fx);
    const v = fade(fy);
    const w = fade(fz);

    const n000 = gradDot3(hash3(ix, iy, iz, period, seed), fx, fy, fz);
    const n100 = gradDot3(hash3(ix + 1, iy, iz, period, seed), fx - 1.0, fy, fz);
    const n010 = gradDot3(hash3(ix, iy + 1, iz, period, seed), fx, fy - 1.0, fz);
    const n110 = gradDot3(hash3(ix + 1, iy + 1, iz, period, seed), fx - 1.0, fy - 1.0, fz);
    const n001 = gradDot3(hash3(ix, iy, iz + 1, period, seed), fx, fy, fz - 1.0);
    const n101 = gradDot3(hash3(ix + 1, iy, iz + 1, period, seed), fx - 1.0, fy, fz - 1.0);
    const n011 = gradDot3(hash3(ix, iy + 1, iz + 1, period, seed), fx, fy - 1.0, fz - 1.0);
    const n111 = gradDot3(hash3(ix + 1, iy + 1, iz + 1, period, seed), fx - 1.0, fy - 1.0, fz - 1.0);

    const nx00 = lerp(n000, n100, u);
    const nx10 = lerp(n010, n110, u);
    const nx01 = lerp(n001, n101, u);
    const nx11 = lerp(n011, n111, u);
    const nxy0 = lerp(nx00, nx10, v);
    const nxy1 = lerp(nx01, nx11, v);
    return std.math.clamp(0.5 + 0.5 * lerp(nxy0, nxy1, w), 0.0, 1.0);
}

fn worleyTileable3D(x: f32, y: f32, z: f32, cells: i32, seed: u32) f32 {
    const fc = @as(f32, @floatFromInt(cells));
    const px = x * fc;
    const py = y * fc;
    const pz = z * fc;

    const ix: i32 = @intFromFloat(@floor(px));
    const iy: i32 = @intFromFloat(@floor(py));
    const iz: i32 = @intFromFloat(@floor(pz));

    var min_d2: f32 = 10.0;
    var dz: i32 = -1;
    while (dz <= 1) : (dz += 1) {
        var dy: i32 = -1;
        while (dy <= 1) : (dy += 1) {
            var dx: i32 = -1;
            while (dx <= 1) : (dx += 1) {
                const cx = ix + dx;
                const cy = iy + dy;
                const cz = iz + dz;
                const h = hash3(cx, cy, cz, cells, seed);
                const jx = @as(f32, @floatFromInt(h & 1023)) / 1023.0;
                const jy = @as(f32, @floatFromInt((h >> 10) & 1023)) / 1023.0;
                const jz = @as(f32, @floatFromInt((h >> 20) & 1023)) / 1023.0;
                const vx = @as(f32, @floatFromInt(cx)) + jx - px;
                const vy = @as(f32, @floatFromInt(cy)) + jy - py;
                const vz = @as(f32, @floatFromInt(cz)) + jz - pz;
                const d2 = vx * vx + vy * vy + vz * vz;
                if (d2 < min_d2) min_d2 = d2;
            }
        }
    }
    // Inverted Worley cellular billow (1 - distance)
    return std.math.clamp(1.0 - @sqrt(min_d2), 0.0, 1.0);
}

inline fn remap(val: f32, old_min: f32, old_max: f32, new_min: f32, new_max: f32) f32 {
    const t = std.math.clamp((val - old_min) / (old_max - old_min), 0.0, 1.0);
    return new_min + t * (new_max - new_min);
}

inline fn toU8(v: f32) u8 {
    return @intFromFloat(std.math.clamp(v, 0.0, 1.0) * 255.0 + 0.5);
}

pub fn buildAndUploadCloudLuts(alloc: std.mem.Allocator) !u64 {
    lut_reset();

    var hasher = std.crypto.hash.Blake3.init(.{});

    // 1. 32x32x32x4 Shape Perlin-Worley LUT
    const shape_bytes = 32 * 32 * 32 * 4;
    const shape_buf = try alloc.alloc(u8, shape_bytes);
    defer alloc.free(shape_buf);

    for (0..32) |iz| {
        const z = (@as(f32, @floatFromInt(iz)) + 0.5) / 32.0;
        for (0..32) |iy| {
            const y = (@as(f32, @floatFromInt(iy)) + 0.5) / 32.0;
            for (0..32) |ix| {
                const x = (@as(f32, @floatFromInt(ix)) + 0.5) / 32.0;
                const p0 = perlinTileable3D(x, y, z, 4, 11);
                const p1 = perlinTileable3D(x, y, z, 8, 29);
                const p2 = perlinTileable3D(x, y, z, 16, 47);
                const pfbm = p0 * 0.625 + p1 * 0.25 + p2 * 0.125;

                const w0 = worleyTileable3D(x, y, z, 4, 101);
                const w1 = worleyTileable3D(x, y, z, 8, 211);
                const w2 = worleyTileable3D(x, y, z, 16, 307);

                const pw = remap(pfbm, -(1.0 - w0) * 0.35, 1.0, 0.0, 1.0);
                const off = ((iz * 32 + iy) * 32 + ix) * 4;
                shape_buf[off + 0] = toU8(pw);
                shape_buf[off + 1] = toU8(w0);
                shape_buf[off + 2] = toU8(w1);
                shape_buf[off + 3] = toU8(w2);
            }
        }
    }
    hasher.update(shape_buf);
    lut_upload(0x00000, @intCast(@intFromPtr(shape_buf.ptr)), @intCast(shape_bytes));

    // 2. 16x16x16x4 Detail Worley Erode LUT
    const detail_bytes = 16 * 16 * 16 * 4;
    const detail_buf = try alloc.alloc(u8, detail_bytes);
    defer alloc.free(detail_buf);

    for (0..16) |iz| {
        const z = (@as(f32, @floatFromInt(iz)) + 0.5) / 16.0;
        for (0..16) |iy| {
            const y = (@as(f32, @floatFromInt(iy)) + 0.5) / 16.0;
            for (0..16) |ix| {
                const x = (@as(f32, @floatFromInt(ix)) + 0.5) / 16.0;
                const d0 = worleyTileable3D(x, y, z, 4, 503);
                const d1 = worleyTileable3D(x, y, z, 8, 607);
                const d2 = worleyTileable3D(x, y, z, 16, 709);
                const dfbm = d0 * 0.625 + d1 * 0.25 + d2 * 0.125;
                const off = ((iz * 16 + iy) * 16 + ix) * 4;
                detail_buf[off + 0] = toU8(d0);
                detail_buf[off + 1] = toU8(d1);
                detail_buf[off + 2] = toU8(d2);
                detail_buf[off + 3] = toU8(dfbm);
            }
        }
    }
    hasher.update(detail_buf);
    lut_upload(0x20000, @intCast(@intFromPtr(detail_buf.ptr)), @intCast(detail_bytes));

    // 3. 64x64 Blue-noise-like spatiotemporal R2 / interleaved gradient noise LUT
    const bn_buf = try alloc.alloc(f32, 64 * 64);
    defer alloc.free(bn_buf);
    for (0..64) |py| {
        const fy = @as(f32, @floatFromInt(py));
        for (0..64) |px| {
            const fx = @as(f32, @floatFromInt(px));
            // Jimenez interleaved gradient noise (high-pass blue-noise spectral distribution)
            const ign = @mod(52.9829189 * @mod(0.06711056 * fx + 0.00583715 * fy, 1.0), 1.0);
            bn_buf[py * 64 + px] = ign;
        }
    }
    hasher.update(std.mem.sliceAsBytes(bn_buf));
    lut_upload(0x24000, @intCast(@intFromPtr(bn_buf.ptr)), @intCast(64 * 64 * @sizeOf(f32)));

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}

inline fn unpackRgba(packed_u32: u32) @Vector(4, f32) {
    const inv255: f32 = 1.0 / 255.0;
    return .{
        @as(f32, @floatFromInt(packed_u32 & 0xFF)) * inv255,
        @as(f32, @floatFromInt((packed_u32 >> 8) & 0xFF)) * inv255,
        @as(f32, @floatFromInt((packed_u32 >> 16) & 0xFF)) * inv255,
        @as(f32, @floatFromInt((packed_u32 >> 24) & 0xFF)) * inv255,
    };
}

pub fn sampleShape3D(u: f32, v: f32, w: f32) @Vector(4, f32) {
    const sx = @mod(u, 1.0) * 32.0;
    const sy = @mod(v, 1.0) * 32.0;
    const sz = @mod(w, 1.0) * 32.0;
    const ix: i32 = @intFromFloat(@floor(sx));
    const iy: i32 = @intFromFloat(@floor(sy));
    const iz: i32 = @intFromFloat(@floor(sz));
    const fx: @Vector(4, f32) = @splat(sx - @as(f32, @floatFromInt(ix)));
    const fy: @Vector(4, f32) = @splat(sy - @as(f32, @floatFromInt(iy)));
    const fz: @Vector(4, f32) = @splat(sz - @as(f32, @floatFromInt(iz)));

    const c000 = unpackRgba(@bitCast(lut_read_shape_u32(ix, iy, iz)));
    const c100 = unpackRgba(@bitCast(lut_read_shape_u32(ix + 1, iy, iz)));
    const c010 = unpackRgba(@bitCast(lut_read_shape_u32(ix, iy + 1, iz)));
    const c110 = unpackRgba(@bitCast(lut_read_shape_u32(ix + 1, iy + 1, iz)));
    const c001 = unpackRgba(@bitCast(lut_read_shape_u32(ix, iy, iz + 1)));
    const c101 = unpackRgba(@bitCast(lut_read_shape_u32(ix + 1, iy, iz + 1)));
    const c011 = unpackRgba(@bitCast(lut_read_shape_u32(ix, iy + 1, iz + 1)));
    const c111 = unpackRgba(@bitCast(lut_read_shape_u32(ix + 1, iy + 1, iz + 1)));

    const c00 = c000 + (c100 - c000) * fx;
    const c10 = c010 + (c110 - c010) * fx;
    const c01 = c001 + (c101 - c001) * fx;
    const c11 = c011 + (c111 - c011) * fx;
    const c0 = c00 + (c10 - c00) * fy;
    const c1 = c01 + (c11 - c01) * fy;
    return c0 + (c1 - c0) * fz;
}

pub fn sampleDetail3D(u: f32, v: f32, w: f32) f32 {
    const sx = @mod(u, 1.0) * 16.0;
    const sy = @mod(v, 1.0) * 16.0;
    const sz = @mod(w, 1.0) * 16.0;
    const ix: i32 = @intFromFloat(@floor(sx));
    const iy: i32 = @intFromFloat(@floor(sy));
    const iz: i32 = @intFromFloat(@floor(sz));
    const fx: @Vector(4, f32) = @splat(sx - @as(f32, @floatFromInt(ix)));
    const fy: @Vector(4, f32) = @splat(sy - @as(f32, @floatFromInt(iy)));
    const fz: @Vector(4, f32) = @splat(sz - @as(f32, @floatFromInt(iz)));

    const c000 = unpackRgba(@bitCast(lut_read_detail_u32(ix, iy, iz)));
    const c100 = unpackRgba(@bitCast(lut_read_detail_u32(ix + 1, iy, iz)));
    const c010 = unpackRgba(@bitCast(lut_read_detail_u32(ix, iy + 1, iz)));
    const c110 = unpackRgba(@bitCast(lut_read_detail_u32(ix + 1, iy + 1, iz)));
    const c001 = unpackRgba(@bitCast(lut_read_detail_u32(ix, iy, iz + 1)));
    const c101 = unpackRgba(@bitCast(lut_read_detail_u32(ix + 1, iy, iz + 1)));
    const c011 = unpackRgba(@bitCast(lut_read_detail_u32(ix, iy + 1, iz + 1)));
    const c111 = unpackRgba(@bitCast(lut_read_detail_u32(ix + 1, iy + 1, iz + 1)));

    const c00 = c000 + (c100 - c000) * fx;
    const c10 = c010 + (c110 - c010) * fx;
    const c01 = c001 + (c101 - c001) * fx;
    const c11 = c011 + (c111 - c011) * fx;
    const c0 = c00 + (c10 - c00) * fy;
    const c1 = c01 + (c11 - c01) * fy;
    const res = c0 + (c1 - c0) * fz;
    return res[3];
}

pub fn sampleBlueNoise(px: i32, py: i32) f32 {
    return lut_read_blue_noise(px, py);
}
