const std = @import("std");
const mat3 = @import("mat3.zig");

const Vec3 = mat3.Vec3;
const Mat3 = mat3.Mat3;

pub const TetElement = struct {
    n: [4]u32,
    dm_inv: Mat3,
    rest_vol: f64,
    mu: f64,
    lambda: f64,
};

pub const TetMesh = struct {
    num_nodes: usize,
    num_tets: usize,
    num_dofs: usize,
    x0: []f64,
    x: []f64,
    v: []f64,
    mass: []f64,
    pinned: []u8,
    tets: []TetElement,

    fn gridIndex(ix: usize, iy: usize, iz: usize, vy: usize, vz: usize) usize {
        return (ix * vy + iy) * vz + iz;
    }

    fn addTet(self: *TetMesh, n0: u32, n1: u32, n2_in: u32, n3_in: u32, density: f64, youngs: f64, poisson: f64) void {
        var n2 = n2_in;
        var n3 = n3_in;

        const p0 = Vec3.init(self.x0[n0 * 3], self.x0[n0 * 3 + 1], self.x0[n0 * 3 + 2]);
        const p1 = Vec3.init(self.x0[n1 * 3], self.x0[n1 * 3 + 1], self.x0[n1 * 3 + 2]);
        var p2 = Vec3.init(self.x0[n2 * 3], self.x0[n2 * 3 + 1], self.x0[n2 * 3 + 2]);
        var p3 = Vec3.init(self.x0[n3 * 3], self.x0[n3 * 3 + 1], self.x0[n3 * 3 + 2]);

        var dm = Mat3.fromCols(p1.sub(p0), p2.sub(p0), p3.sub(p0));
        var d = dm.det();
        if (d < 0.0) {
            const tn = n2;
            n2 = n3;
            n3 = tn;
            const tp = p2;
            p2 = p3;
            p3 = tp;
            dm = Mat3.fromCols(p1.sub(p0), p2.sub(p0), p3.sub(p0));
            d = dm.det();
        }

        const vol = d / 6.0;
        const idx = self.num_tets;
        self.num_tets += 1;
        self.tets[idx] = .{
            .n = .{ n0, n1, n2, n3 },
            .dm_inv = dm.inv(),
            .rest_vol = vol,
            .mu = youngs / (2.0 * (1.0 + poisson)),
            .lambda = (youngs * poisson) / ((1.0 + poisson) * (1.0 - 2.0 * poisson)),
        };

        const qm = 0.25 * density * vol;
        inline for (0..4) |k| {
            const base = @as(usize, self.tets[idx].n[k]) * 3;
            self.mass[base + 0] += qm;
            self.mass[base + 1] += qm;
            self.mass[base + 2] += qm;
        }
    }

    /// Build a conforming 5-tet-per-hex hyperelastic silicone/organ mesh.
    pub fn initSiliconeOrgan(alloc: std.mem.Allocator, nx: usize, ny: usize, nz: usize, lx: f64, ly: f64, lz: f64) !TetMesh {
        const vx = nx + 1;
        const vy = ny + 1;
        const vz = nz + 1;
        const num_nodes = vx * vy * vz;
        const num_dofs = num_nodes * 3;
        const max_tets = nx * ny * nz * 5;

        var m = TetMesh{
            .num_nodes = num_nodes,
            .num_tets = 0,
            .num_dofs = num_dofs,
            .x0 = try alloc.alloc(f64, num_dofs),
            .x = try alloc.alloc(f64, num_dofs),
            .v = try alloc.alloc(f64, num_dofs),
            .mass = try alloc.alloc(f64, num_dofs),
            .pinned = try alloc.alloc(u8, num_nodes),
            .tets = try alloc.alloc(TetElement, max_tets),
        };

        @memset(m.v, 0.0);
        @memset(m.mass, 0.0);
        @memset(m.pinned, 0);

        const dx = lx / @as(f64, @floatFromInt(nx));
        const dy = ly / @as(f64, @floatFromInt(ny));
        const dz = lz / @as(f64, @floatFromInt(nz));

        for (0..vx) |ix| {
            const cx = (@as(f64, @floatFromInt(ix)) - 0.5 * @as(f64, @floatFromInt(nx))) * dx;
            for (0..vy) |iy| {
                const cy = @as(f64, @floatFromInt(iy)) * dy + 0.15;
                for (0..vz) |iz| {
                    const cz = (@as(f64, @floatFromInt(iz)) - 0.5 * @as(f64, @floatFromInt(nz))) * dz;
                    const nid = gridIndex(ix, iy, iz, vy, vz);

                    // Subtle organic balloon bulge in the middle
                    const u = (@as(f64, @floatFromInt(iy)) / @as(f64, @floatFromInt(ny))) - 0.5;
                    const bulge = 1.0 + 0.14 * (0.25 - u * u);

                    m.x0[nid * 3 + 0] = cx * bulge;
                    m.x0[nid * 3 + 1] = cy;
                    m.x0[nid * 3 + 2] = cz * bulge;

                    m.x[nid * 3 + 0] = m.x0[nid * 3 + 0];
                    m.x[nid * 3 + 1] = m.x0[nid * 3 + 1];
                    m.x[nid * 3 + 2] = m.x0[nid * 3 + 2];

                    // Pin 4 bottom corner nodes to prevent rigid drift while allowing full squash/recovery
                    if (iy == 0 and (ix == 0 or ix == nx) and (iz == 0 or iz == nz)) {
                        m.pinned[nid] = 1;
                    }
                }
            }
        }

        for (0..nx) |ix| {
            for (0..ny) |iy| {
                for (0..nz) |iz| {
                    const v000: u32 = @intCast(gridIndex(ix, iy, iz, vy, vz));
                    const v100: u32 = @intCast(gridIndex(ix + 1, iy, iz, vy, vz));
                    const v010: u32 = @intCast(gridIndex(ix, iy + 1, iz, vy, vz));
                    const v110: u32 = @intCast(gridIndex(ix + 1, iy + 1, iz, vy, vz));
                    const v001: u32 = @intCast(gridIndex(ix, iy, iz + 1, vy, vz));
                    const v101: u32 = @intCast(gridIndex(ix + 1, iy, iz + 1, vy, vz));
                    const v011: u32 = @intCast(gridIndex(ix, iy + 1, iz + 1, vy, vz));
                    const v111: u32 = @intCast(gridIndex(ix + 1, iy + 1, iz + 1, vy, vz));

                    // Soft hyperelastic silicone / rubber balloon (nearly incompressible nu = 0.43)
                    const is_shell = (ix == 0 or ix + 1 == nx or iy == 0 or iy + 1 == ny or iz == 0 or iz + 1 == nz);
                    const youngs: f64 = if (is_shell) 4.2e4 else 1.8e4;
                    const poisson: f64 = if (is_shell) 0.43 else 0.40;
                    const density: f64 = 1100.0;

                    if (((ix + iy + iz) & 1) == 0) {
                        m.addTet(v000, v100, v110, v101, density, youngs, poisson);
                        m.addTet(v000, v110, v010, v011, density, youngs, poisson);
                        m.addTet(v000, v001, v101, v011, density, youngs, poisson);
                        m.addTet(v111, v110, v101, v011, density, youngs, poisson);
                        m.addTet(v000, v110, v101, v011, density, youngs, poisson);
                    } else {
                        m.addTet(v100, v110, v010, v111, density, youngs, poisson);
                        m.addTet(v000, v100, v010, v001, density, youngs, poisson);
                        m.addTet(v100, v001, v101, v111, density, youngs, poisson);
                        m.addTet(v010, v001, v011, v111, density, youngs, poisson);
                        m.addTet(v100, v010, v001, v111, density, youngs, poisson);
                    }
                }
            }
        }

        return m;
    }
};
