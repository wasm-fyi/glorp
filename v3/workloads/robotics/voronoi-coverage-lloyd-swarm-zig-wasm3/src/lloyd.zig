const std = @import("std");
const geom = @import("geom.zig");
const density = @import("density.zig");

pub const MAX_DRONES: usize = 36;

pub const Swarm = struct {
    n: usize,
    pos: []geom.Vec2,
    cells: []geom.Polygon,
    moments: []density.CellMoments,
    order: []usize,

    pub fn init(allocator: std.mem.Allocator, n: usize) !Swarm {
        return .{
            .n = n,
            .pos = try allocator.alloc(geom.Vec2, n),
            .cells = try allocator.alloc(geom.Polygon, n),
            .moments = try allocator.alloc(density.CellMoments, n),
            .order = try allocator.alloc(usize, n),
        };
    }

    pub fn computeVoronoiCells(self: *Swarm, arena: *const geom.Polygon) void {
        var i: usize = 0;
        while (i < self.n) : (i += 1) {
            const pi = self.pos[i];
            // Sort neighbor indices by squared distance for faster early bounding pruning
            var cnt: usize = 0;
            var j: usize = 0;
            while (j < self.n) : (j += 1) {
                if (j == i) continue;
                self.order[cnt] = j;
                cnt += 1;
            }
            const Ctx = struct {
                pi: geom.Vec2,
                pos: []const geom.Vec2,
                pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
                    return ctx.pos[a].distSq(ctx.pi) < ctx.pos[b].distSq(ctx.pi);
                }
            };
            std.sort.insertion(usize, self.order[0..cnt], Ctx{ .pi = pi, .pos = self.pos }, Ctx.lessThan);

            var cell = arena.*;
            const pi_norm2 = pi.x * pi.x + pi.y * pi.y;

            for (self.order[0..cnt]) |nb| {
                const pj = self.pos[nb];
                const d2 = pi.distSq(pj);
                const max_r2 = cell.maxRadiusSq(pi);
                // Early geometric pruning: bisector is at distance d/2 from pi,
                // so if (d/2)^2 > max_r2 => d2 > 4 * max_r2, half-plane contains entire cell.
                if (d2 > 4.0 * max_r2 + 1e-9) break;

                const nx = pj.x - pi.x;
                const ny = pj.y - pi.y;
                const c = 0.5 * ((pj.x * pj.x + pj.y * pj.y) - pi_norm2);
                cell = geom.clipHalfPlane(&cell, nx, ny, c);
                if (cell.len < 3) break;
            }
            self.cells[i] = cell;
        }
    }

    pub fn lloydStep(self: *Swarm, arena: *const geom.Polygon, field: *const density.DensityField, gain: f64) struct { total_cost: f64, total_area: f64 } {
        self.computeVoronoiCells(arena);
        var total_cost: f64 = 0.0;
        var total_area: f64 = 0.0;

        var i: usize = 0;
        while (i < self.n) : (i += 1) {
            const mom = density.integrateCell(&self.cells[i], self.pos[i], field);
            self.moments[i] = mom;
            total_cost += mom.cost;
            total_area += mom.area;
        }

        // Proportional Lloyd centroid control p_i <- p_i + gain * (C_i - p_i)
        i = 0;
        while (i < self.n) : (i += 1) {
            const c = self.moments[i].centroid;
            self.pos[i].x += gain * (c.x - self.pos[i].x);
            self.pos[i].y += gain * (c.y - self.pos[i].y);
        }

        return .{ .total_cost = total_cost, .total_area = total_area };
    }
};
