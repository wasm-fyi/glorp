const std = @import("std");
const morton = @import("morton.zig");

pub const MAX_VOXELS: usize = 131072;

pub const SceneStats = struct {
    total_emitted: usize,
    unique_voxels: usize,
    menger_voxels: usize,
    colonnade_voxels: usize,
    gyroid_voxels: usize,
    torus_voxels: usize,
};

fn emitVoxel(
    out: []morton.VoxelInput,
    count: *usize,
    x: u32,
    y: u32,
    z: u32,
    nx: f32,
    ny: f32,
    nz: f32,
    material: u8,
    contour: u8,
) void {
    if (x >= morton.GRID_RES or y >= morton.GRID_RES or z >= morton.GRID_RES) return;
    if (count.* >= out.len) return;
    out[count.*] = .{
        .morton = morton.encode3D(x, y, z),
        .oct_normal = morton.encodeOctahedralNormal(nx, ny, nz),
        .material = material,
        .contour = contour,
    };
    count.* += 1;
}

/// Test whether (lx, ly, lz) in [0, 27)^3 belongs to a Level-3 Menger sponge.
inline fn isMengerSolid(lx: u32, ly: u32, lz: u32) bool {
    var x = lx;
    var y = ly;
    var z = lz;
    var iter: u32 = 0;
    while (iter < 3) : (iter += 1) {
        const mx = x % 3;
        const my = y % 3;
        const mz = z % 3;
        const center_count = @as(u32, @intFromBool(mx == 1)) +
            @as(u32, @intFromBool(my == 1)) +
            @as(u32, @intFromBool(mz == 1));
        if (center_count >= 2) return false;
        x /= 3;
        y /= 3;
        z /= 3;
    }
    return true;
}

/// Emit hollow surface shell of a 27^3 Level-3 Menger sponge placed at power-of-two aligned origin
/// so identical 32^3 subtrees across 4 quadrants deduplicate cleanly in the SVDAG.
fn emitMengerPavilion(out: []morton.VoxelInput, count: *usize, ox: u32, oy: u32, oz: u32) usize {
    const start = count.*;
    var z: u32 = 0;
    while (z < 27) : (z += 1) {
        var y: u32 = 0;
        while (y < 27) : (y += 1) {
            var x: u32 = 0;
            while (x < 27) : (x += 1) {
                if (!isMengerSolid(x, y, z)) continue;

                // Surface check: emit only boundary voxels (6-connected)
                const nx_p = x + 1 >= 27 or !isMengerSolid(x + 1, y, z);
                const nx_m = x == 0 or !isMengerSolid(x - 1, y, z);
                const ny_p = y + 1 >= 27 or !isMengerSolid(x, y + 1, z);
                const ny_m = y == 0 or !isMengerSolid(x, y - 1, z);
                const nz_p = z + 1 >= 27 or !isMengerSolid(x, y, z + 1);
                const nz_m = z == 0 or !isMengerSolid(x, y, z - 1);

                if (!(nx_p or nx_m or ny_p or ny_m or nz_p or nz_m)) continue;

                const fnx: f32 = @as(f32, if (nx_p) 1.0 else 0.0) - @as(f32, if (nx_m) 1.0 else 0.0);
                const fny: f32 = @as(f32, if (ny_p) 1.0 else 0.0) - @as(f32, if (ny_m) 1.0 else 0.0);
                const fnz: f32 = @as(f32, if (nz_p) 1.0 else 0.0) - @as(f32, if (nz_m) 1.0 else 0.0);
                const mat: u8 = if ((y == 0 or y == 26)) 2 else 1;
                emitVoxel(out, count, ox + x, oy + y, oz + z, fnx, fny, fnz, mat, 0x3A);
            }
        }
    }
    return count.* - start;
}

/// Emit a repeating classical architectural column + capital + base block aligned to 64-voxel grid cells.
/// Tiling 4x4 = 16 identical columns creates deep subtree reuse in the SVDAG.
fn emitColumnModule(out: []morton.VoxelInput, count: *usize, ox: u32, oy: u32, oz: u32) usize {
    const start = count.*;
    var y: u32 = 0;
    while (y < 48) : (y += 1) {
        const is_base_or_cap = (y < 6) or (y >= 42);
        var z: u32 = 0;
        while (z < 16) : (z += 1) {
            var x: u32 = 0;
            while (x < 16) : (x += 1) {
                if (is_base_or_cap) {
                    const on_outer = (x == 1 or x == 14 or z == 1 or z == 14 or y == 0 or y == 5 or y == 42 or y == 47);
                    const in_box = (x >= 1 and x <= 14 and z >= 1 and z <= 14);
                    if (in_box and on_outer) {
                        const nx: f32 = if (x == 1) -1.0 else if (x == 14) 1.0 else 0.0;
                        const ny: f32 = if (y == 0 or y == 42) -1.0 else if (y == 5 or y == 47) 1.0 else 0.0;
                        const nz: f32 = if (z == 1) -1.0 else if (z == 14) 1.0 else 0.0;
                        emitVoxel(out, count, ox + x, oy + y, oz + z, nx, ny, nz, 3, 0x42);
                    }
                } else {
                    // Fluted cylindrical shaft: radius ~5.2 centered at (7.5, 7.5)
                    const dx = @as(f32, @floatFromInt(x)) - 7.5;
                    const dz = @as(f32, @floatFromInt(z)) - 7.5;
                    const r2 = dx * dx + dz * dz;
                    if (r2 >= 18.0 and r2 <= 30.0) {
                        emitVoxel(out, count, ox + x, oy + y, oz + z, dx, 0.0, dz, 4, 0x55);
                    }
                }
            }
        }
    }
    return count.* - start;
}

/// Emit an implicit gyroid TPMS surface shell inside a 48^3 volume placed in the center of the 1024^3 scene.
fn emitGyroidShell(out: []morton.VoxelInput, count: *usize, ox: u32, oy: u32, oz: u32) usize {
    const start = count.*;
    const scale: f32 = 2.0 * std.math.pi / 24.0;
    var z: u32 = 0;
    while (z < 48) : (z += 1) {
        const fz = @as(f32, @floatFromInt(z)) * scale;
        const sz = @sin(fz);
        const cz = @cos(fz);
        var y: u32 = 0;
        while (y < 48) : (y += 1) {
            const fy = @as(f32, @floatFromInt(y)) * scale;
            const sy = @sin(fy);
            const cy = @cos(fy);
            var x: u32 = 0;
            while (x < 48) : (x += 1) {
                // Spherical envelope to bound the gyroid neatly
                const ex = @as(f32, @floatFromInt(x)) - 23.5;
                const ey = @as(f32, @floatFromInt(y)) - 23.5;
                const ez = @as(f32, @floatFromInt(z)) - 23.5;
                if (ex * ex + ey * ey + ez * ez > 22.0 * 22.0) continue;

                const fx = @as(f32, @floatFromInt(x)) * scale;
                const sx = @sin(fx);
                const cx = @cos(fx);
                const g = sx * cy + sy * cz + sz * cx;
                if (@abs(g) < 0.14) {
                    const gx = cx * cy - sz * sx;
                    const gy = -sx * sy + cy * cz;
                    const gz = -sy * sz + cz * cx;
                    emitVoxel(out, count, ox + x, oy + y, oz + z, gx, gy, gz, 5, 0x6C);
                }
            }
        }
    }
    return count.* - start;
}

/// Emit a smooth torus surface shell near the upper dome of the scene.
fn emitTorusShell(out: []morton.VoxelInput, count: *usize, cx: u32, cy: u32, cz: u32) usize {
    const start = count.*;
    const major_r: f32 = 22.0;
    const minor_r: f32 = 7.0;
    const box: i32 = 31;
    var dz: i32 = -box;
    while (dz <= box) : (dz += 1) {
        var dy: i32 = -10;
        while (dy <= 10) : (dy += 1) {
            var dx: i32 = -box;
            while (dx <= box) : (dx += 1) {
                const fx: f32 = @floatFromInt(dx);
                const fy: f32 = @floatFromInt(dy);
                const fz: f32 = @floatFromInt(dz);
                const r_xz = @sqrt(fx * fx + fz * fz);
                if (r_xz < 1e-4) continue;
                const q = r_xz - major_r;
                const dist = @sqrt(q * q + fy * fy) - minor_r;
                if (@abs(dist) < 0.72) {
                    const inv_r = 1.0 / r_xz;
                    const nx = q * fx * inv_r;
                    const ny = fy;
                    const nz = q * fz * inv_r;
                    const gx: u32 = @intCast(@as(i32, @intCast(cx)) + dx);
                    const gy: u32 = @intCast(@as(i32, @intCast(cy)) + dy);
                    const gz: u32 = @intCast(@as(i32, @intCast(cz)) + dz);
                    emitVoxel(out, count, gx, gy, gz, nx, ny, nz, 6, 0x79);
                }
            }
        }
    }
    return count.* - start;
}

/// Generate a rich multi-structure billion-voxel (1024^3 virtual grid) scene.
pub fn generateBillionVoxelScene(out: []morton.VoxelInput) SceneStats {
    var count: usize = 0;

    // 1. Four symmetric Level-3 Menger sponge pavilions aligned to 128-voxel octree tiles
    var menger_voxels: usize = 0;
    const menger_origins = [_][3]u32{
        .{ 256, 256, 256 },
        .{ 640, 256, 256 },
        .{ 256, 256, 640 },
        .{ 640, 256, 640 },
    };
    for (menger_origins) |o| {
        menger_voxels += emitMengerPavilion(out, &count, o[0], o[1], o[2]);
    }

    // 2. 4x4 tiled architectural colonnade aligned to 64-voxel octree boundaries
    var colonnade_voxels: usize = 0;
    var iz: u32 = 0;
    while (iz < 4) : (iz += 1) {
        var ix: u32 = 0;
        while (ix < 4) : (ix += 1) {
            const ox = 256 + ix * 128;
            const oz = 256 + iz * 128;
            colonnade_voxels += emitColumnModule(out, &count, ox, 384, oz);
        }
    }

    // 3. Central implicit Gyroid TPMS shell at (480, 480, 480)
    const gyroid_voxels = emitGyroidShell(out, &count, 480, 480, 480);

    // 4. Crowning torus ring at (512, 576, 512)
    const torus_voxels = emitTorusShell(out, &count, 512, 576, 512);

    const total_emitted = count;
    const unique_voxels = morton.sortAndDeduplicate(out[0..total_emitted]);

    return .{
        .total_emitted = total_emitted,
        .unique_voxels = unique_voxels,
        .menger_voxels = menger_voxels,
        .colonnade_voxels = colonnade_voxels,
        .gyroid_voxels = gyroid_voxels,
        .torus_voxels = torus_voxels,
    };
}
