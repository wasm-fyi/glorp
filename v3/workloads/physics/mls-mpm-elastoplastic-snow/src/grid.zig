const std = @import("std");

/// 3D Background APIC Eulerian grid: 48 x 48 x 48 = 110,592 nodes
pub const GRID_N: usize = 48;
pub const GRID_SIZE: usize = GRID_N * GRID_N * GRID_N;
pub const DX: f32 = 1.0 / @as(f32, @floatFromInt(GRID_N));
pub const INV_DX: f32 = @as(f32, @floatFromInt(GRID_N));

/// Packed SIMD node: [vx_or_px, vy_or_py, vz_or_pz, mass]
pub const GridNode = @Vector(4, f32);

pub const Grid = struct {
    nodes: []GridNode,

    pub fn clear(self: *Grid) void {
        @memset(self.nodes, @as(GridNode, @splat(0.0)));
    }

    pub inline fn idx(ix: usize, iy: usize, iz: usize) usize {
        return (ix * GRID_N + iy) * GRID_N + iz;
    }

    /// Normalize grid momenta by mass, apply gravity, sticky/friction box walls,
    /// and a rigid central impact sphere/wedge collider.
    pub fn update(self: *Grid, dt: f32, gravity_y: f32) u32 {
        const bound: usize = 3;
        const max_b: usize = GRID_N - 4;
        const zero4: GridNode = @splat(0.0);

        // Rigid impact sphere near lower-center to crunch & fracture colliding snowballs
        const sph_cx: f32 = 0.50;
        const sph_cy: f32 = 0.24;
        const sph_cz: f32 = 0.50;
        const sph_r: f32 = 0.105;
        const sph_r2: f32 = sph_r * sph_r;

        var active_count: u32 = 0;

        for (0..GRID_N) |ix| {
            const gx = @as(f32, @floatFromInt(ix)) * DX;
            for (0..GRID_N) |iy| {
                const gy = @as(f32, @floatFromInt(iy)) * DX;
                const row_base = (ix * GRID_N + iy) * GRID_N;
                for (0..GRID_N) |iz| {
                    const node = self.nodes[row_base + iz];
                    const mass = node[3];
                    if (mass <= 1e-10) {
                        self.nodes[row_base + iz] = zero4;
                        continue;
                    }
                    active_count += 1;

                    const inv_m = 1.0 / mass;
                    var vx = node[0] * inv_m;
                    var vy = node[1] * inv_m + dt * gravity_y;
                    var vz = node[2] * inv_m;

                    // Domain box boundaries with separating + Coulomb friction floor
                    if (ix < bound and vx < 0.0) vx = 0.0;
                    if (ix > max_b and vx > 0.0) vx = 0.0;
                    if (iz < bound and vz < 0.0) vz = 0.0;
                    if (iz > max_b and vz > 0.0) vz = 0.0;
                    if (iy > max_b and vy > 0.0) vy = 0.0;
                    if (iy < bound) {
                        // Sticky/frictional ground contact
                        if (vy < 0.0) {
                            const vn = -vy;
                            const vt2 = vx * vx + vz * vz;
                            if (vt2 > 1e-12) {
                                const vt = @sqrt(vt2);
                                const friction: f32 = 0.55;
                                const scale = @max(0.0, 1.0 - friction * vn / vt);
                                vx *= scale;
                                vz *= scale;
                            }
                            vy = 0.0;
                        }
                    }

                    // Rigid central impact sphere collider
                    const gz = @as(f32, @floatFromInt(iz)) * DX;
                    const rx = gx - sph_cx;
                    const ry = gy - sph_cy;
                    const rz = gz - sph_cz;
                    const r2 = rx * rx + ry * ry + rz * rz;
                    if (r2 < sph_r2 and r2 > 1e-10) {
                        const inv_r = 1.0 / @sqrt(r2);
                        const nx = rx * inv_r;
                        const ny = ry * inv_r;
                        const nz = rz * inv_r;
                        const vn = vx * nx + vy * ny + vz * nz;
                        if (vn < 0.0) {
                            vx -= vn * nx;
                            vy -= vn * ny;
                            vz -= vn * nz;
                            // Tangential friction on sphere
                            vx *= 0.85;
                            vy *= 0.85;
                            vz *= 0.85;
                        }
                    }

                    self.nodes[row_base + iz] = GridNode{ vx, vy, vz, mass };
                }
            }
        }
        return active_count;
    }
};

/// Quadratic B-spline 1D weights for fractional coordinate fx in [0.5, 1.5]
pub inline fn quadBSplineWeights(fx: f32) [3]f32 {
    const a = 1.5 - fx;
    const b = fx - 1.0;
    const c = fx - 0.5;
    return .{
        0.5 * a * a,
        0.75 - b * b,
        0.5 * c * c,
    };
}
