const std = @import("std");

pub const NX: usize = 64;
pub const NY: usize = 64;
pub const NCELLS: usize = NX * NY;
pub const NU: usize = (NX + 1) * NY;
pub const NV: usize = NX * (NY + 1);
pub const DX: f32 = 1.0 / 64.0;
pub const INV_DX: f32 = 64.0;

pub const T_AMB: f32 = 300.0;
pub const T_IGN: f32 = 1150.0;
pub const T_MAX: f32 = 2350.0;

pub const SimParams = struct {
    rho_fuel: f32,
    rho_prod: f32,
    burn_speed: f32, // Normal burning velocity S_n
    buoy_temp: f32,  // Thermal buoyancy coefficient
    buoy_soot: f32,  // Soot gravity weight
    vort_eps: f32,   // Vorticity confinement strength
    cool_rate: f32,  // T^4 radiative cooling rate
    soot_rate: f32,  // Soot nucleation rate
    dt: f32,
    is_campfire: bool,
};

pub const FireGrid = struct {
    // Staggered MAC velocity components
    u: []f32,
    v: []f32,
    u_tmp: []f32,
    v_tmp: []f32,
    u_aux: []f32,
    v_aux: []f32,

    // Cell-centered combustion fields
    phi: []f32,      // Flame-front signed distance level set (<=0 fuel, >0 hot products)
    phi_tmp: []f32,
    phi0: []f32,
    nx_norm: []f32,  // Flame surface unit normal X
    ny_norm: []f32,  // Flame surface unit normal Y
    curv: []f32,     // Mean flame curvature kappa

    temp: []f32,     // Gas temperature (K)
    soot: []f32,     // Soot concentration [0, 1]
    fuel: []f32,     // Unburned fuel mass fraction [0, 1]
    s_tmp: []f32,
    s_aux: []f32,

    // Pressure projection & vorticity confinement buffers
    pressure: []f32,
    rhs: []f32,
    cg_r: []f32,
    cg_z: []f32,
    cg_p: []f32,
    cg_ap: []f32,
    cg_diag: []f32,
    vort: []f32,

    pub fn init(alloc: std.mem.Allocator) !FireGrid {
        return FireGrid{
            .u = try alloc.alloc(f32, NU),
            .v = try alloc.alloc(f32, NV),
            .u_tmp = try alloc.alloc(f32, NU),
            .v_tmp = try alloc.alloc(f32, NV),
            .u_aux = try alloc.alloc(f32, NU),
            .v_aux = try alloc.alloc(f32, NV),
            .phi = try alloc.alloc(f32, NCELLS),
            .phi_tmp = try alloc.alloc(f32, NCELLS),
            .phi0 = try alloc.alloc(f32, NCELLS),
            .nx_norm = try alloc.alloc(f32, NCELLS),
            .ny_norm = try alloc.alloc(f32, NCELLS),
            .curv = try alloc.alloc(f32, NCELLS),
            .temp = try alloc.alloc(f32, NCELLS),
            .soot = try alloc.alloc(f32, NCELLS),
            .fuel = try alloc.alloc(f32, NCELLS),
            .s_tmp = try alloc.alloc(f32, NCELLS),
            .s_aux = try alloc.alloc(f32, NCELLS),
            .pressure = try alloc.alloc(f32, NCELLS),
            .rhs = try alloc.alloc(f32, NCELLS),
            .cg_r = try alloc.alloc(f32, NCELLS),
            .cg_z = try alloc.alloc(f32, NCELLS),
            .cg_p = try alloc.alloc(f32, NCELLS),
            .cg_ap = try alloc.alloc(f32, NCELLS),
            .cg_diag = try alloc.alloc(f32, NCELLS),
            .vort = try alloc.alloc(f32, NCELLS),
        };
    }

    pub fn clear(self: *FireGrid) void {
        @memset(self.u, 0.0);
        @memset(self.v, 0.0);
        @memset(self.u_tmp, 0.0);
        @memset(self.v_tmp, 0.0);
        @memset(self.u_aux, 0.0);
        @memset(self.v_aux, 0.0);
        @memset(self.phi, 1.0);
        @memset(self.phi_tmp, 1.0);
        @memset(self.phi0, 1.0);
        @memset(self.nx_norm, 0.0);
        @memset(self.ny_norm, 1.0);
        @memset(self.curv, 0.0);
        @memset(self.temp, T_AMB);
        @memset(self.soot, 0.0);
        @memset(self.fuel, 0.0);
        @memset(self.pressure, 0.0);
        @memset(self.rhs, 0.0);
        @memset(self.vort, 0.0);
    }

    pub inline fn cIdx(i: usize, j: usize) usize {
        return j * NX + i;
    }

    pub inline fn uIdx(i: usize, j: usize) usize {
        return j * (NX + 1) + i;
    }

    pub inline fn vIdx(i: usize, j: usize) usize {
        return j * NX + i;
    }

    pub inline fn sampleCell(field: []const f32, x: f32, y: f32) f32 {
        const cx = std.math.clamp(x - 0.5, 0.0, @as(f32, @floatFromInt(NX - 1)) - 1.0e-4);
        const cy = std.math.clamp(y - 0.5, 0.0, @as(f32, @floatFromInt(NY - 1)) - 1.0e-4);
        const ix0: usize = @intFromFloat(cx);
        const iy0: usize = @intFromFloat(cy);
        const ix1: usize = @min(ix0 + 1, NX - 1);
        const iy1: usize = @min(iy0 + 1, NY - 1);
        const fx = cx - @as(f32, @floatFromInt(ix0));
        const fy = cy - @as(f32, @floatFromInt(iy0));

        const v00 = field[cIdx(ix0, iy0)];
        const v10 = field[cIdx(ix1, iy0)];
        const v01 = field[cIdx(ix0, iy1)];
        const v11 = field[cIdx(ix1, iy1)];

        const b0 = v00 + fx * (v10 - v00);
        const b1 = v01 + fx * (v11 - v01);
        return b0 + fy * (b1 - b0);
    }

    pub inline fn sampleU(u_field: []const f32, x: f32, y: f32) f32 {
        const cx = std.math.clamp(x, 0.0, @as(f32, @floatFromInt(NX)) - 1.0e-4);
        const cy = std.math.clamp(y - 0.5, 0.0, @as(f32, @floatFromInt(NY - 1)) - 1.0e-4);
        const ix0: usize = @intFromFloat(cx);
        const iy0: usize = @intFromFloat(cy);
        const ix1: usize = @min(ix0 + 1, NX);
        const iy1: usize = @min(iy0 + 1, NY - 1);
        const fx = cx - @as(f32, @floatFromInt(ix0));
        const fy = cy - @as(f32, @floatFromInt(iy0));

        const v00 = u_field[uIdx(ix0, iy0)];
        const v10 = u_field[uIdx(ix1, iy0)];
        const v01 = u_field[uIdx(ix0, iy1)];
        const v11 = u_field[uIdx(ix1, iy1)];

        return (v00 + fx * (v10 - v00)) * (1.0 - fy) + (v01 + fx * (v11 - v01)) * fy;
    }

    pub inline fn sampleV(v_field: []const f32, x: f32, y: f32) f32 {
        const cx = std.math.clamp(x - 0.5, 0.0, @as(f32, @floatFromInt(NX - 1)) - 1.0e-4);
        const cy = std.math.clamp(y, 0.0, @as(f32, @floatFromInt(NY)) - 1.0e-4);
        const ix0: usize = @intFromFloat(cx);
        const iy0: usize = @intFromFloat(cy);
        const ix1: usize = @min(ix0 + 1, NX - 1);
        const iy1: usize = @min(iy0 + 1, NY);
        const fx = cx - @as(f32, @floatFromInt(ix0));
        const fy = cy - @as(f32, @floatFromInt(iy0));

        const v00 = v_field[vIdx(ix0, iy0)];
        const v10 = v_field[vIdx(ix1, iy0)];
        const v01 = v_field[vIdx(ix0, iy1)];
        const v11 = v_field[vIdx(ix1, iy1)];

        return (v00 + fx * (v10 - v00)) * (1.0 - fy) + (v01 + fx * (v11 - v01)) * fy;
    }

    pub fn enforceVelocityBoundaries(self: *FireGrid, is_campfire: bool) void {
        // Solid side walls: u = 0 at i = 0 and i = NX
        for (0..NY) |j| {
            self.u[uIdx(0, j)] = 0.0;
            self.u[uIdx(NX, j)] = 0.0;
        }
        // Bottom wall solid (or inflow burner in campfire mode), top wall open outflow
        for (0..NX) |i| {
            if (!is_campfire) {
                self.v[vIdx(i, 0)] = 0.0;
            } else {
                const x = (@as(f32, @floatFromInt(i)) + 0.5) * DX;
                if (@abs(x - 0.5) > 0.16) {
                    self.v[vIdx(i, 0)] = 0.0;
                }
            }
            // Open-top outflow boundary (zero normal gradient)
            self.v[vIdx(i, NY)] = self.v[vIdx(i, NY - 1)];
        }
    }
};
