const std = @import("std");
const geom = @import("geom.zig");

pub const MAX_HOTSPOTS: usize = 4;

pub const Hotspot = struct {
    cx: f64,
    cy: f64,
    amp: f64,
    inv_2sigma2: f64,
};

pub const DensityField = struct {
    ambient: f64,
    hotspots: [MAX_HOTSPOTS]Hotspot,
    count: usize,

    pub fn eval(self: *const DensityField, x: f64, y: f64) f64 {
        // SIMD128 4-lane evaluation across up to 4 Gaussian sensory hotspots
        const vx: @Vector(4, f64) = @splat(x);
        const vy: @Vector(4, f64) = @splat(y);
        var cx_arr = [4]f64{ 0.0, 0.0, 0.0, 0.0 };
        var cy_arr = [4]f64{ 0.0, 0.0, 0.0, 0.0 };
        var amp_arr = [4]f64{ 0.0, 0.0, 0.0, 0.0 };
        var inv_arr = [4]f64{ 0.0, 0.0, 0.0, 0.0 };

        var k: usize = 0;
        while (k < self.count and k < MAX_HOTSPOTS) : (k += 1) {
            cx_arr[k] = self.hotspots[k].cx;
            cy_arr[k] = self.hotspots[k].cy;
            amp_arr[k] = self.hotspots[k].amp;
            inv_arr[k] = self.hotspots[k].inv_2sigma2;
        }

        const cx_v: @Vector(4, f64) = cx_arr;
        const cy_v: @Vector(4, f64) = cy_arr;
        const amp_v: @Vector(4, f64) = amp_arr;
        const inv_v: @Vector(4, f64) = inv_arr;

        const dx = vx - cx_v;
        const dy = vy - cy_v;
        const arg = -(dx * dx + dy * dy) * inv_v;
        const ex = @exp(arg);
        const contrib = amp_v * ex;
        return self.ambient + @reduce(.Add, contrib);
    }
};

pub const CellMoments = struct {
    area: f64,
    mass: f64,
    centroid: geom.Vec2,
    cost: f64,
};

// 7-point symmetric Dunavant quadrature rule on reference triangle (degree-5 exact)
const Q_WEIGHTS = [7]f64{
    0.2250000000000000,
    0.1323941527885062,
    0.1323941527885062,
    0.1323941527885062,
    0.1259391805448272,
    0.1259391805448272,
    0.1259391805448272,
};

const Q_BARY = [7][3]f64{
    .{ 0.3333333333333333, 0.3333333333333333, 0.3333333333333333 },
    .{ 0.0597158717897700, 0.4701420641051150, 0.4701420641051150 },
    .{ 0.4701420641051150, 0.0597158717897700, 0.4701420641051150 },
    .{ 0.4701420641051150, 0.4701420641051150, 0.0597158717897700 },
    .{ 0.7974269853530873, 0.1012865073234563, 0.1012865073234563 },
    .{ 0.1012865073234563, 0.7974269853530873, 0.1012865073234563 },
    .{ 0.1012865073234563, 0.1012865073234563, 0.7974269853530873 },
};

pub fn integrateCell(poly: *const geom.Polygon, site: geom.Vec2, field: *const DensityField) CellMoments {
    if (poly.len < 3) {
        return .{ .area = 0.0, .mass = 0.0, .centroid = site, .cost = 0.0 };
    }

    var total_area: f64 = 0.0;
    var total_mass: f64 = 0.0;
    var mx: f64 = 0.0;
    var my: f64 = 0.0;
    var total_cost: f64 = 0.0;

    const v0 = poly.pts[0];
    var k: usize = 1;
    while (k + 1 < poly.len) : (k += 1) {
        const v1 = poly.pts[k];
        const v2 = poly.pts[k + 1];
        const tri_area = 0.5 * @abs((v1.x - v0.x) * (v2.y - v0.y) - (v2.x - v0.x) * (v1.y - v0.y));
        if (tri_area <= 1e-13) continue;
        total_area += tri_area;

        var q: usize = 0;
        while (q < 7) : (q += 1) {
            const b = Q_BARY[q];
            const px = b[0] * v0.x + b[1] * v1.x + b[2] * v2.x;
            const py = b[0] * v0.y + b[1] * v1.y + b[2] * v2.y;
            const w = tri_area * Q_WEIGHTS[q] * field.eval(px, py);
            total_mass += w;
            mx += w * px;
            my += w * py;
            const dx = px - site.x;
            const dy = py - site.y;
            total_cost += w * (dx * dx + dy * dy);
        }
    }

    if (total_mass <= 1e-14) {
        return .{ .area = total_area, .mass = 0.0, .centroid = site, .cost = 0.0 };
    }
    return .{
        .area = total_area,
        .mass = total_mass,
        .centroid = .{ .x = mx / total_mass, .y = my / total_mass },
        .cost = total_cost,
    };
}
