const std = @import("std");
const mesh_mod = @import("mesh.zig");

/// 30^3 active voxel resolution + 1-cell exterior halo on all sides => 32^3 = 32,768 grid cells.
pub const GRID_DIM: usize = 32;
pub const GRID_TOTAL: usize = GRID_DIM * GRID_DIM * GRID_DIM;
pub const MAX_ACTIVE_VOXELS: usize = 32768;

pub const CELL_EMPTY: u8 = 0;
pub const CELL_SURFACE: u8 = 1;
pub const CELL_OUTSIDE: u8 = 2;
pub const CELL_INTERIOR: u8 = 3;

pub const Voxel = struct {
    x: u16,
    y: u16,
    z: u16,
    kind: u16, // CELL_SURFACE or CELL_INTERIOR
};

pub const VoxelStats = struct {
    total_voxels: usize,
    surface_voxels: usize,
    interior_voxels: usize,
    voxel_size: f32,
};

pub const Voxelizer = struct {
    grid: [GRID_TOTAL]u8,
    bfs_queue: [GRID_TOTAL]u32,
    voxels: [MAX_ACTIVE_VOXELS]Voxel,
    voxel_count: usize,

    inline fn cellIdx(x: usize, y: usize, z: usize) usize {
        return (z * GRID_DIM + y) * GRID_DIM + x;
    }

    /// Voxelize a closed 3D triangle mesh using exact 13-axis SAT surface rasterization
    /// followed by 6-connected exterior BFS flood-fill to classify solid interior voxels.
    pub fn voxelize(self: *Voxelizer, m: *const mesh_mod.Mesh) VoxelStats {
        @memset(&self.grid, CELL_EMPTY);
        self.voxel_count = 0;

        // Map mesh AABB into interior [1 .. GRID_DIM - 2] leaving 1-cell border for BFS flood-fill
        const span_x = m.bmax[0] - m.bmin[0];
        const span_y = m.bmax[1] - m.bmin[1];
        const span_z = m.bmax[2] - m.bmin[2];
        const max_span = @max(span_x, @max(span_y, span_z));
        const active_dim: f32 = @floatFromInt(GRID_DIM - 2);
        const h = (max_span + 1e-4) / active_dim;
        const inv_h = 1.0 / h;
        const half = [3]f32{ h * 0.505, h * 0.505, h * 0.505 };

        const ox = m.bmin[0] - h;
        const oy = m.bmin[1] - h;
        const oz = m.bmin[2] - h;

        // 1. Exact SAT triangle-AABB surface voxelization
        var ti: usize = 0;
        while (ti < m.count) : (ti += 1) {
            const tri = m.tris[ti];
            const tmin_x = @min(tri.v0[0], @min(tri.v1[0], tri.v2[0]));
            const tmin_y = @min(tri.v0[1], @min(tri.v1[1], tri.v2[1]));
            const tmin_z = @min(tri.v0[2], @min(tri.v1[2], tri.v2[2]));
            const tmax_x = @max(tri.v0[0], @max(tri.v1[0], tri.v2[0]));
            const tmax_y = @max(tri.v0[1], @max(tri.v1[1], tri.v2[1]));
            const tmax_z = @max(tri.v0[2], @max(tri.v1[2], tri.v2[2]));

            const x0: usize = @intFromFloat(std.math.clamp(@floor((tmin_x - ox) * inv_h), 1.0, active_dim));
            const y0: usize = @intFromFloat(std.math.clamp(@floor((tmin_y - oy) * inv_h), 1.0, active_dim));
            const z0: usize = @intFromFloat(std.math.clamp(@floor((tmin_z - oz) * inv_h), 1.0, active_dim));
            const x1: usize = @intFromFloat(std.math.clamp(@floor((tmax_x - ox) * inv_h), 1.0, active_dim));
            const y1: usize = @intFromFloat(std.math.clamp(@floor((tmax_y - oy) * inv_h), 1.0, active_dim));
            const z1: usize = @intFromFloat(std.math.clamp(@floor((tmax_z - oz) * inv_h), 1.0, active_dim));

            var vz = z0;
            while (vz <= z1) : (vz += 1) {
                const cz = oz + (@as(f32, @floatFromInt(vz)) + 0.5) * h;
                var vy = y0;
                while (vy <= y1) : (vy += 1) {
                    const cy = oy + (@as(f32, @floatFromInt(vy)) + 0.5) * h;
                    var vx = x0;
                    while (vx <= x1) : (vx += 1) {
                        const idx = cellIdx(vx, vy, vz);
                        if (self.grid[idx] == CELL_SURFACE) continue;
                        const cx = ox + (@as(f32, @floatFromInt(vx)) + 0.5) * h;
                        if (mesh_mod.triangleIntersectsBox(tri, .{ cx, cy, cz }, half)) {
                            self.grid[idx] = CELL_SURFACE;
                        }
                    }
                }
            }
        }

        // 2. 6-connected exterior BFS flood-fill from corner (0, 0, 0)
        var q_head: usize = 0;
        var q_tail: usize = 0;
        self.grid[0] = CELL_OUTSIDE;
        self.bfs_queue[q_tail] = 0;
        q_tail += 1;

        while (q_head < q_tail) {
            const cur = self.bfs_queue[q_head];
            q_head += 1;
            const cx: usize = cur & (GRID_DIM - 1);
            const cy: usize = (cur >> 5) & (GRID_DIM - 1);
            const cz: usize = cur >> 10;

            if (cx > 0) {
                const n = cur - 1;
                if (self.grid[n] == CELL_EMPTY) {
                    self.grid[n] = CELL_OUTSIDE;
                    self.bfs_queue[q_tail] = n;
                    q_tail += 1;
                }
            }
            if (cx + 1 < GRID_DIM) {
                const n = cur + 1;
                if (self.grid[n] == CELL_EMPTY) {
                    self.grid[n] = CELL_OUTSIDE;
                    self.bfs_queue[q_tail] = n;
                    q_tail += 1;
                }
            }
            if (cy > 0) {
                const n: u32 = cur - @as(u32, GRID_DIM);
                if (self.grid[n] == CELL_EMPTY) {
                    self.grid[n] = CELL_OUTSIDE;
                    self.bfs_queue[q_tail] = n;
                    q_tail += 1;
                }
            }
            if (cy + 1 < GRID_DIM) {
                const n: u32 = cur + @as(u32, GRID_DIM);
                if (self.grid[n] == CELL_EMPTY) {
                    self.grid[n] = CELL_OUTSIDE;
                    self.bfs_queue[q_tail] = n;
                    q_tail += 1;
                }
            }
            if (cz > 0) {
                const n: u32 = cur - @as(u32, GRID_DIM * GRID_DIM);
                if (self.grid[n] == CELL_EMPTY) {
                    self.grid[n] = CELL_OUTSIDE;
                    self.bfs_queue[q_tail] = n;
                    q_tail += 1;
                }
            }
            if (cz + 1 < GRID_DIM) {
                const n: u32 = cur + @as(u32, GRID_DIM * GRID_DIM);
                if (self.grid[n] == CELL_EMPTY) {
                    self.grid[n] = CELL_OUTSIDE;
                    self.bfs_queue[q_tail] = n;
                    q_tail += 1;
                }
            }
        }

        // 3. Collect all solid (SURFACE + INTERIOR) voxels into flat memory64 pool
        var surface_cnt: usize = 0;
        var interior_cnt: usize = 0;
        var z: usize = 1;
        while (z < GRID_DIM - 1) : (z += 1) {
            var y: usize = 1;
            while (y < GRID_DIM - 1) : (y += 1) {
                var x: usize = 1;
                while (x < GRID_DIM - 1) : (x += 1) {
                    const idx = cellIdx(x, y, z);
                    const cell = self.grid[idx];
                    if (cell == CELL_SURFACE or cell == CELL_EMPTY) {
                        const kind: u16 = if (cell == CELL_SURFACE) CELL_SURFACE else CELL_INTERIOR;
                        if (kind == CELL_SURFACE) surface_cnt += 1 else interior_cnt += 1;
                        self.grid[idx] = @intCast(kind);
                        self.voxels[self.voxel_count] = .{
                            .x = @intCast(x),
                            .y = @intCast(y),
                            .z = @intCast(z),
                            .kind = kind,
                        };
                        self.voxel_count += 1;
                    }
                }
            }
        }

        return .{
            .total_voxels = self.voxel_count,
            .surface_voxels = surface_cnt,
            .interior_voxels = interior_cnt,
            .voxel_size = h,
        };
    }
};
