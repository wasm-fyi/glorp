const std = @import("std");

pub const GRID_DIM: usize = 16;
pub const GRID_CELLS: usize = GRID_DIM * GRID_DIM;

pub const ScopeSummary = struct {
    active_cells: u32,
    peak_radius_q15: i32,
    center_mass_q15: i32,
    side_mass_q15: i32,
};

pub const LissajousScope = struct {
    grid: [GRID_CELLS]f32,
    quadrant_hits: [4]u32,
    peak_radius: f32,

    pub fn init() LissajousScope {
        return .{
            .grid = @splat(0.0),
            .quadrant_hits = @splat(0),
            .peak_radius = 0.0,
        };
    }

    pub fn reset(self: *LissajousScope) void {
        @memset(&self.grid, 0.0);
        @memset(&self.quadrant_hits, 0);
        self.peak_radius = 0.0;
    }

    pub fn renderBlock(self: *LissajousScope, left: []const f32, right: []const f32) ScopeSummary {
        const inv_sqrt2: f32 = 0.7071067811865475;
        const decay: f32 = 0.90;

        for (&self.grid) |*cell| {
            cell.* *= decay;
        }

        for (left, right) |l, r| {
            // Rotate 45 degrees into goniometer axes: X = Side, Y = Mid
            const x = std.math.clamp((l - r) * inv_sqrt2, -1.0, 1.0);
            const y = std.math.clamp((l + r) * inv_sqrt2, -1.0, 1.0);
            const rad = @sqrt(x * x + y * y);
            if (rad > self.peak_radius) self.peak_radius = rad;

            const fx = (x * 0.5 + 0.5) * @as(f32, @floatFromInt(GRID_DIM - 1));
            const fy = (y * 0.5 + 0.5) * @as(f32, @floatFromInt(GRID_DIM - 1));
            const gx: usize = @intFromFloat(std.math.clamp(fx + 0.5, 0.0, @as(f32, @floatFromInt(GRID_DIM - 1))));
            const gy: usize = @intFromFloat(std.math.clamp(fy + 0.5, 0.0, @as(f32, @floatFromInt(GRID_DIM - 1))));

            self.grid[gy * GRID_DIM + gx] += 1.0;

            // Quadrant classification:
            // 0: Mid-dominant (|M| >= |S|, M >= 0)
            // 1: Side-right (|S| > |M|, S >= 0)
            // 2: Anti-phase / Mid-neg (|M| >= |S|, M < 0)
            // 3: Side-left (|S| > |M|, S < 0)
            const ax = @abs(x);
            const ay = @abs(y);
            if (ay >= ax) {
                if (y >= 0.0) {
                    self.quadrant_hits[0] += 1;
                } else {
                    self.quadrant_hits[2] += 1;
                }
            } else {
                if (x >= 0.0) {
                    self.quadrant_hits[1] += 1;
                } else {
                    self.quadrant_hits[3] += 1;
                }
            }
        }

        var active: u32 = 0;
        var center_mass: f32 = 0.0;
        var side_mass: f32 = 0.0;
        for (0..GRID_DIM) |gy| {
            for (0..GRID_DIM) |gx| {
                const v = self.grid[gy * GRID_DIM + gx];
                if (v > 0.25) active += 1;
                const dx = @as(f32, @floatFromInt(gx)) - 7.5;
                if (@abs(dx) <= 2.5) {
                    center_mass += v;
                } else {
                    side_mass += v;
                }
            }
        }

        const tot = center_mass + side_mass;
        const c_norm = if (tot > 1e-9) center_mass / tot else 0.0;
        const s_norm = if (tot > 1e-9) side_mass / tot else 0.0;

        return .{
            .active_cells = active,
            .peak_radius_q15 = @intFromFloat(std.math.clamp(self.peak_radius * 32767.0, 0.0, 65535.0)),
            .center_mass_q15 = @intFromFloat(std.math.clamp(c_norm * 32767.0, 0.0, 32767.0)),
            .side_mass_q15 = @intFromFloat(std.math.clamp(s_norm * 32767.0, 0.0, 32767.0)),
        };
    }
};
