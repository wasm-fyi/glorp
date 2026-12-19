const std = @import("std");

/// Maximum octree depth: 10 => 1024^3 = 1,073,741,824 virtual voxels.
pub const MAX_DEPTH: u5 = 10;
pub const GRID_RES: u32 = 1 << MAX_DEPTH; // 1024

pub const VoxelInput = struct {
    morton: u32,
    oct_normal: u16,
    material: u8,
    contour: u8,
};

/// Spread 10 bits of `v` so each bit occupies positions 0, 3, 6, ..., 27.
pub inline fn splitBy3(v_in: u32) u32 {
    var x: u32 = v_in & 0x3FF;
    x = (x | (x << 16)) & 0x030000FF;
    x = (x | (x << 8)) & 0x0300F00F;
    x = (x | (x << 4)) & 0x030C30C3;
    x = (x | (x << 2)) & 0x09249249;
    return x;
}

/// Compact bits at positions 0, 3, 6, ..., 27 back into a 10-bit coordinate.
pub inline fn compactBy3(v_in: u32) u32 {
    var x: u32 = v_in & 0x09249249;
    x = (x ^ (x >> 2)) & 0x030C30C3;
    x = (x ^ (x >> 4)) & 0x0300F00F;
    x = (x ^ (x >> 8)) & 0x030000FF;
    x = (x ^ (x >> 16)) & 0x000003FF;
    return x;
}

/// Encode 3D coordinates (x, y, z) in [0, 1023] to a 30-bit Z-order Morton code.
pub inline fn encode3D(x: u32, y: u32, z: u32) u32 {
    return splitBy3(x) | (splitBy3(y) << 1) | (splitBy3(z) << 2);
}

/// Decode a 30-bit Z-order Morton code back to (x, y, z).
pub inline fn decode3D(code: u32) [3]u32 {
    return .{
        compactBy3(code),
        compactBy3(code >> 1),
        compactBy3(code >> 2),
    };
}

/// Extract child octant index [0..7] at octree depth `level` (0 = root children, 9 = leaf level).
pub inline fn octantAtLevel(code: u32, level: u5) u3 {
    const shift: u5 = @intCast((@as(u32, MAX_DEPTH) - 1 - @as(u32, level)) * 3);
    return @truncate((code >> shift) & 0x7);
}

/// Encode a unit 3D normal vector into 16-bit octahedral representation (2x 8-bit signed).
pub fn encodeOctahedralNormal(nx: f32, ny: f32, nz: f32) u16 {
    const l1 = @abs(nx) + @abs(ny) + @abs(nz);
    if (l1 < 1e-6) return 0x7F7F;
    var ox = nx / l1;
    var oy = ny / l1;
    if (nz < 0.0) {
        const sx: f32 = if (ox >= 0.0) 1.0 else -1.0;
        const sy: f32 = if (oy >= 0.0) 1.0 else -1.0;
        const tmp_x = (1.0 - @abs(oy)) * sx;
        const tmp_y = (1.0 - @abs(ox)) * sy;
        ox = tmp_x;
        oy = tmp_y;
    }
    const qx_f = std.math.clamp(ox * 127.0 + 127.5, 0.0, 255.0);
    const qy_f = std.math.clamp(oy * 127.0 + 127.5, 0.0, 255.0);
    const qx: u16 = @intFromFloat(qx_f);
    const qy: u16 = @intFromFloat(qy_f);
    return (qx << 8) | qy;
}

/// Decode a 16-bit octahedral normal back to a unit `@Vector(4, f32)` (w = 0).
pub fn decodeOctahedralNormal(oct: u16) @Vector(4, f32) {
    const qx: f32 = @floatFromInt((oct >> 8) & 0xFF);
    const qy: f32 = @floatFromInt(oct & 0xFF);
    var nx = (qx - 127.5) / 127.0;
    var ny = (qy - 127.5) / 127.0;
    const nz = 1.0 - @abs(nx) - @abs(ny);
    if (nz < 0.0) {
        const sx: f32 = if (nx >= 0.0) 1.0 else -1.0;
        const sy: f32 = if (ny >= 0.0) 1.0 else -1.0;
        const tmp_x = (1.0 - @abs(ny)) * sx;
        const tmp_y = (1.0 - @abs(nx)) * sy;
        nx = tmp_x;
        ny = tmp_y;
    }
    const len_sq = nx * nx + ny * ny + nz * nz;
    const inv_len: f32 = if (len_sq > 1e-8) 1.0 / @sqrt(len_sq) else 1.0;
    return .{ nx * inv_len, ny * inv_len, nz * inv_len, 0.0 };
}

fn lessThanMorton(_: void, a: VoxelInput, b: VoxelInput) bool {
    if (a.morton != b.morton) return a.morton < b.morton;
    return a.material < b.material;
}

/// Sort voxel inputs by Morton code using std.sort.pdq and deduplicate identical coordinates.
pub fn sortAndDeduplicate(voxels: []VoxelInput) usize {
    if (voxels.len == 0) return 0;
    std.sort.pdq(VoxelInput, voxels, {}, lessThanMorton);
    var write: usize = 1;
    var read: usize = 1;
    while (read < voxels.len) : (read += 1) {
        if (voxels[read].morton != voxels[write - 1].morton) {
            voxels[write] = voxels[read];
            write += 1;
        }
    }
    return write;
}
