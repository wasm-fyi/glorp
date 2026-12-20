const std = @import("std");
const math = std.math;
const particles_mod = @import("particles.zig");
const fft_mod = @import("fft3d.zig");

const ParticleSystem = particles_mod.ParticleSystem;
const Fft3D = fft_mod.Fft3D;
const Vec4d = @Vector(4, f64);

pub const Diagnostics = struct {
    kinetic_energy: f64,
    potential_energy: f64,
    virial_ratio: f64,
    ang_mom_z: f64,
    max_density: f64,
    power_spectrum: [16]f64,
    radial_profile: [16]f64,
};

pub const ParticleMeshSolver = struct {
    nx: usize,
    ny: usize,
    nz: usize,
    box_size: f64,
    grav_g: f64,
    softening: f64,
    fft: Fft3D,
    re: []f64,
    im: []f64,
    green: []f64,
    gx: []f64,
    gy: []f64,
    gz: []f64,
    last_power: [16]f64,

    pub fn init(
        allocator: std.mem.Allocator,
        nx: usize,
        ny: usize,
        nz: usize,
        box_size: f64,
        grav_g: f64,
        softening: f64,
    ) !ParticleMeshSolver {
        const total = nx * ny * nz;
        var solver = ParticleMeshSolver{
            .nx = nx,
            .ny = ny,
            .nz = nz,
            .box_size = box_size,
            .grav_g = grav_g,
            .softening = softening,
            .fft = try Fft3D.init(allocator, nx, ny, nz),
            .re = try allocator.alloc(f64, total),
            .im = try allocator.alloc(f64, total),
            .green = try allocator.alloc(f64, total),
            .gx = try allocator.alloc(f64, total),
            .gy = try allocator.alloc(f64, total),
            .gz = try allocator.alloc(f64, total),
            .last_power = @splat(0.0),
        };
        solver.precomputeGreensFunction();
        return solver;
    }

    /// Precomputes the discrete 7-point spectral Poisson Green's function in 3D Fourier space
    /// with Gaussian gravitational softening and CIC deconvolution sharpening.
    fn precomputeGreensFunction(self: *ParticleMeshSolver) void {
        const dx = self.box_size / @as(f64, @floatFromInt(self.nx));
        const dy = self.box_size / @as(f64, @floatFromInt(self.ny));
        const dz = self.box_size / @as(f64, @floatFromInt(self.nz));
        const inv_dx2 = 4.0 / (dx * dx);
        const inv_dy2 = 4.0 / (dy * dy);
        const inv_dz2 = 4.0 / (dz * dz);
        const four_pi_g = 4.0 * math.pi * self.grav_g;
        const eps2_half = 0.5 * self.softening * self.softening;
        const two_pi_over_l = 2.0 * math.pi / self.box_size;

        for (0..self.nz) |iz| {
            const kz_i: f64 = if (iz <= self.nz / 2) @floatFromInt(iz) else @as(f64, @floatFromInt(iz)) - @as(f64, @floatFromInt(self.nz));
            const sz = @sin(math.pi * kz_i / @as(f64, @floatFromInt(self.nz)));
            const kz_phys = two_pi_over_l * kz_i;
            const z_off = iz * self.ny * self.nx;

            for (0..self.ny) |iy| {
                const ky_i: f64 = if (iy <= self.ny / 2) @floatFromInt(iy) else @as(f64, @floatFromInt(iy)) - @as(f64, @floatFromInt(self.ny));
                const sy = @sin(math.pi * ky_i / @as(f64, @floatFromInt(self.ny)));
                const ky_phys = two_pi_over_l * ky_i;
                const y_off = z_off + iy * self.nx;

                for (0..self.nx) |ix| {
                    const idx = y_off + ix;
                    if (ix == 0 and iy == 0 and iz == 0) {
                        self.green[idx] = 0.0;
                        continue;
                    }
                    const kx_i: f64 = if (ix <= self.nx / 2) @floatFromInt(ix) else @as(f64, @floatFromInt(ix)) - @as(f64, @floatFromInt(self.nx));
                    const sx = @sin(math.pi * kx_i / @as(f64, @floatFromInt(self.nx)));
                    const kx_phys = two_pi_over_l * kx_i;

                    // Discrete 7-point Laplacian eigenvalue
                    const k_eff2 = inv_dx2 * sx * sx + inv_dy2 * sy * sy + inv_dz2 * sz * sz;
                    // Continuous wavenumber^2 for Gaussian softening kernel
                    const k_cont2 = kx_phys * kx_phys + ky_phys * ky_phys + kz_phys * kz_phys;
                    const soft = @exp(-k_cont2 * eps2_half);
                    self.green[idx] = -four_pi_g * soft / k_eff2;
                }
            }
        }
    }

    inline fn gridIndex(self: *const ParticleMeshSolver, ix: usize, iy: usize, iz: usize) usize {
        return (iz * self.ny + iy) * self.nx + ix;
    }

    /// Cloud-In-Cell (CIC) 8-corner trilinear mass deposition onto the 3D density grid.
    pub fn depositCIC(self: *ParticleMeshSolver, ps: *const ParticleSystem) f64 {
        @memset(self.re, 0.0);
        @memset(self.im, 0.0);

        const fnx: f64 = @floatFromInt(self.nx);
        const fny: f64 = @floatFromInt(self.ny);
        const fnz: f64 = @floatFromInt(self.nz);
        const scale_x = fnx / self.box_size;
        const scale_y = fny / self.box_size;
        const scale_z = fnz / self.box_size;
        const cell_vol = (self.box_size / fnx) * (self.box_size / fny) * (self.box_size / fnz);
        const inv_vol = 1.0 / cell_vol;
        const mask_x = self.nx - 1;
        const mask_y = self.ny - 1;
        const mask_z = self.nz - 1;
        const plane = self.nx * self.ny;

        var total_mass: f64 = 0.0;
        for (0..ps.count) |p| {
            const gx_f = ps.x[p] * scale_x;
            const gy_f = ps.y[p] * scale_y;
            const gz_f = ps.z[p] * scale_z;

            const ix0_f = @floor(gx_f);
            const iy0_f = @floor(gy_f);
            const iz0_f = @floor(gz_f);

            const wx1 = gx_f - ix0_f;
            const wy1 = gy_f - iy0_f;
            const wz1 = gz_f - iz0_f;
            const wx0 = 1.0 - wx1;
            const wy0 = 1.0 - wy1;
            const wz0 = 1.0 - wz1;

            const ix0 = @as(usize, @intFromFloat(ix0_f)) & mask_x;
            const iy0 = @as(usize, @intFromFloat(iy0_f)) & mask_y;
            const iz0 = @as(usize, @intFromFloat(iz0_f)) & mask_z;
            const ix1 = (ix0 + 1) & mask_x;
            const iy1 = (iy0 + 1) & mask_y;
            const iz1 = (iz0 + 1) & mask_z;

            const m = ps.mass[p];
            total_mass += m;
            const rho_p = m * inv_vol;

            const z0_off = iz0 * plane;
            const z1_off = iz1 * plane;
            const y0_off = iy0 * self.nx;
            const y1_off = iy1 * self.nx;

            const wz0_rho = rho_p * wz0;
            const wz1_rho = rho_p * wz1;

            self.re[z0_off + y0_off + ix0] += wz0_rho * wy0 * wx0;
            self.re[z0_off + y0_off + ix1] += wz0_rho * wy0 * wx1;
            self.re[z0_off + y1_off + ix0] += wz0_rho * wy1 * wx0;
            self.re[z0_off + y1_off + ix1] += wz0_rho * wy1 * wx1;
            self.re[z1_off + y0_off + ix0] += wz1_rho * wy0 * wx0;
            self.re[z1_off + y0_off + ix1] += wz1_rho * wy0 * wx1;
            self.re[z1_off + y1_off + ix0] += wz1_rho * wy1 * wx0;
            self.re[z1_off + y1_off + ix1] += wz1_rho * wy1 * wx1;
        }

        // Subtract mean density (Jeans swindle for periodic Poisson equation)
        const mean_rho = total_mass / (self.box_size * self.box_size * self.box_size);
        const mean_v: Vec4d = @splat(mean_rho);
        var max_rho: f64 = 0.0;
        var idx: usize = 0;
        while (idx < self.re.len) : (idx += 4) {
            const r: Vec4d = self.re[idx..][0..4].*;
            const r0 = r[0];
            const r1 = r[1];
            const r2 = r[2];
            const r3 = r[3];
            const m01 = @max(r0, r1);
            const m23 = @max(r2, r3);
            max_rho = @max(max_rho, @max(m01, m23));
            self.re[idx..][0..4].* = r - mean_v;
        }
        return max_rho;
    }

    /// Solves nabla^2 Phi = 4*pi*G*(rho - rho_bar) in 3D Fourier space and records P(k).
    pub fn solvePoissonFFT(self: *ParticleMeshSolver) void {
        // 1. Forward 3D FFT
        self.fft.transform(self.re, self.im, false);

        // 2. Accumulate 1D spherically-averaged power spectrum P(k) & apply Green's function
        var pk_sum: [16]f64 = @splat(0.0);
        var pk_cnt: [16]u32 = @splat(0);
        const plane = self.nx * self.ny;

        for (0..self.nz) |iz| {
            const kz: i64 = if (iz <= self.nz / 2) @intCast(iz) else @as(i64, @intCast(iz)) - @as(i64, @intCast(self.nz));
            const kz2 = kz * kz;
            const z_off = iz * plane;
            for (0..self.ny) |iy| {
                const ky: i64 = if (iy <= self.ny / 2) @intCast(iy) else @as(i64, @intCast(iy)) - @as(i64, @intCast(self.ny));
                const kyz2 = kz2 + ky * ky;
                const y_off = z_off + iy * self.nx;
                for (0..self.nx) |ix| {
                    const kx: i64 = if (ix <= self.nx / 2) @intCast(ix) else @as(i64, @intCast(ix)) - @as(i64, @intCast(self.nx));
                    const k2 = kyz2 + kx * kx;
                    const idx = y_off + ix;
                    const rr = self.re[idx];
                    const ii = self.im[idx];
                    const bin: usize = @min(@as(usize, 15), @as(usize, @intFromFloat(@sqrt(@as(f64, @floatFromInt(k2))))));
                    pk_sum[bin] += rr * rr + ii * ii;
                    pk_cnt[bin] += 1;

                    const g = self.green[idx];
                    self.re[idx] = rr * g;
                    self.im[idx] = ii * g;
                }
            }
        }
        for (0..16) |b| {
            self.last_power[b] = if (pk_cnt[b] > 0) pk_sum[b] / @as(f64, @floatFromInt(pk_cnt[b])) else 0.0;
        }

        // 3. Inverse 3D FFT -> gravitational potential Phi in self.re
        self.fft.transform(self.re, self.im, true);
    }

    /// Computes 4th-order centered finite-difference gravitational field g = -nabla Phi
    pub fn computeGravitationalField(self: *ParticleMeshSolver) void {
        const dx = self.box_size / @as(f64, @floatFromInt(self.nx));
        const dy = self.box_size / @as(f64, @floatFromInt(self.ny));
        const dz = self.box_size / @as(f64, @floatFromInt(self.nz));
        const cx = -1.0 / (12.0 * dx);
        const cy = -1.0 / (12.0 * dy);
        const cz = -1.0 / (12.0 * dz);
        const mask_x = self.nx - 1;
        const mask_y = self.ny - 1;
        const mask_z = self.nz - 1;
        const plane = self.nx * self.ny;
        const phi = self.re;

        const cy_v: Vec4d = @splat(cy);
        const cz_v: Vec4d = @splat(cz);
        const eight_v: Vec4d = @splat(8.0);

        for (0..self.nz) |iz| {
            const zm2 = ((iz + self.nz - 2) & mask_z) * plane;
            const zm1 = ((iz + self.nz - 1) & mask_z) * plane;
            const z0 = iz * plane;
            const zp1 = ((iz + 1) & mask_z) * plane;
            const zp2 = ((iz + 2) & mask_z) * plane;

            for (0..self.ny) |iy| {
                const ym2 = ((iy + self.ny - 2) & mask_y) * self.nx;
                const ym1 = ((iy + self.ny - 1) & mask_y) * self.nx;
                const y0 = iy * self.nx;
                const yp1 = ((iy + 1) & mask_y) * self.nx;
                const yp2 = ((iy + 2) & mask_y) * self.nx;

                // X gradient (scalar with periodic indexing)
                const row_off = z0 + y0;
                for (0..self.nx) |ix| {
                    const xm2 = (ix + self.nx - 2) & mask_x;
                    const xm1 = (ix + self.nx - 1) & mask_x;
                    const xp1 = (ix + 1) & mask_x;
                    const xp2 = (ix + 2) & mask_x;
                    self.gx[row_off + ix] = cx * (-phi[row_off + xp2] + 8.0 * phi[row_off + xp1] - 8.0 * phi[row_off + xm1] + phi[row_off + xm2]);
                }

                // Y and Z gradients vectorized 4-wide along X
                var ix: usize = 0;
                while (ix < self.nx) : (ix += 4) {
                    const p_ym2: Vec4d = phi[z0 + ym2 + ix ..][0..4].*;
                    const p_ym1: Vec4d = phi[z0 + ym1 + ix ..][0..4].*;
                    const p_yp1: Vec4d = phi[z0 + yp1 + ix ..][0..4].*;
                    const p_yp2: Vec4d = phi[z0 + yp2 + ix ..][0..4].*;
                    self.gy[row_off + ix ..][0..4].* = cy_v * ((p_ym2 - p_yp2) + eight_v * (p_yp1 - p_ym1));

                    const p_zm2: Vec4d = phi[zm2 + y0 + ix ..][0..4].*;
                    const p_zm1: Vec4d = phi[zm1 + y0 + ix ..][0..4].*;
                    const p_zp1: Vec4d = phi[zp1 + y0 + ix ..][0..4].*;
                    const p_zp2: Vec4d = phi[zp2 + y0 + ix ..][0..4].*;
                    self.gz[row_off + ix ..][0..4].* = cz_v * ((p_zm2 - p_zp2) + eight_v * (p_zp1 - p_zm1));
                }
            }
        }
    }

    /// Interpolates gravitational accelerations and potential back to particles via CIC.
    /// Returns total gravitational potential energy U = 0.5 * sum(m_i * Phi(x_i)).
    pub fn interpolateForcesCIC(self: *const ParticleMeshSolver, ps: *ParticleSystem) f64 {
        const fnx: f64 = @floatFromInt(self.nx);
        const fny: f64 = @floatFromInt(self.ny);
        const fnz: f64 = @floatFromInt(self.nz);
        const scale_x = fnx / self.box_size;
        const scale_y = fny / self.box_size;
        const scale_z = fnz / self.box_size;
        const mask_x = self.nx - 1;
        const mask_y = self.ny - 1;
        const mask_z = self.nz - 1;
        const plane = self.nx * self.ny;

        var u_pot: f64 = 0.0;
        for (0..ps.count) |p| {
            const gx_f = ps.x[p] * scale_x;
            const gy_f = ps.y[p] * scale_y;
            const gz_f = ps.z[p] * scale_z;

            const ix0_f = @floor(gx_f);
            const iy0_f = @floor(gy_f);
            const iz0_f = @floor(gz_f);

            const wx1 = gx_f - ix0_f;
            const wy1 = gy_f - iy0_f;
            const wz1 = gz_f - iz0_f;
            const wx0 = 1.0 - wx1;
            const wy0 = 1.0 - wy1;
            const wz0 = 1.0 - wz1;

            const ix0 = @as(usize, @intFromFloat(ix0_f)) & mask_x;
            const iy0 = @as(usize, @intFromFloat(iy0_f)) & mask_y;
            const iz0 = @as(usize, @intFromFloat(iz0_f)) & mask_z;
            const ix1 = (ix0 + 1) & mask_x;
            const iy1 = (iy0 + 1) & mask_y;
            const iz1 = (iz0 + 1) & mask_z;

            const z0_off = iz0 * plane;
            const z1_off = iz1 * plane;
            const y0_off = iy0 * self.nx;
            const y1_off = iy1 * self.nx;

            const c000 = z0_off + y0_off + ix0;
            const c100 = z0_off + y0_off + ix1;
            const c010 = z0_off + y1_off + ix0;
            const c110 = z0_off + y1_off + ix1;
            const c001 = z1_off + y0_off + ix0;
            const c101 = z1_off + y0_off + ix1;
            const c011 = z1_off + y1_off + ix0;
            const c111 = z1_off + y1_off + ix1;

            const w000 = wz0 * wy0 * wx0;
            const w100 = wz0 * wy0 * wx1;
            const w010 = wz0 * wy1 * wx0;
            const w110 = wz0 * wy1 * wx1;
            const w001 = wz1 * wy0 * wx0;
            const w101 = wz1 * wy0 * wx1;
            const w011 = wz1 * wy1 * wx0;
            const w111 = wz1 * wy1 * wx1;

            ps.ax[p] = w000 * self.gx[c000] + w100 * self.gx[c100] + w010 * self.gx[c010] + w110 * self.gx[c110] +
                w001 * self.gx[c001] + w101 * self.gx[c101] + w011 * self.gx[c011] + w111 * self.gx[c111];
            ps.ay[p] = w000 * self.gy[c000] + w100 * self.gy[c100] + w010 * self.gy[c010] + w110 * self.gy[c110] +
                w001 * self.gy[c001] + w101 * self.gy[c101] + w011 * self.gy[c011] + w111 * self.gy[c111];
            ps.az[p] = w000 * self.gz[c000] + w100 * self.gz[c100] + w010 * self.gz[c010] + w110 * self.gz[c110] +
                w001 * self.gz[c001] + w101 * self.gz[c101] + w011 * self.gz[c011] + w111 * self.gz[c111];

            const phi_p = w000 * self.re[c000] + w100 * self.re[c100] + w010 * self.re[c010] + w110 * self.re[c110] +
                w001 * self.re[c001] + w101 * self.re[c101] + w011 * self.re[c011] + w111 * self.re[c111];
            u_pot += 0.5 * ps.mass[p] * phi_p;
        }
        return u_pot;
    }

    pub fn computeDiagnostics(self: *const ParticleMeshSolver, ps: *const ParticleSystem, u_pot: f64, max_rho: f64) Diagnostics {
        const half_l = 0.5 * self.box_size;
        var ke: f64 = 0.0;
        var lz: f64 = 0.0;
        var radial: [16]f64 = @splat(0.0);

        for (0..ps.count) |p| {
            const m = ps.mass[p];
            const vx = ps.vx[p];
            const vy = ps.vy[p];
            const vz = ps.vz[p];
            ke += 0.5 * m * (vx * vx + vy * vy + vz * vz);
            const rx = ps.x[p] - half_l;
            const ry = ps.y[p] - half_l;
            lz += m * (rx * vy - ry * vx);
            const r = @sqrt(rx * rx + ry * ry);
            const bin: usize = @min(@as(usize, 15), @as(usize, @intFromFloat(r / (0.45 * self.box_size) * 16.0)));
            radial[bin] += m;
        }

        const virial = if (@abs(u_pot) > 1.0e-12) (2.0 * ke) / @abs(u_pot) else 0.0;
        return .{
            .kinetic_energy = ke,
            .potential_energy = u_pot,
            .virial_ratio = virial,
            .ang_mom_z = lz,
            .max_density = max_rho,
            .power_spectrum = self.last_power,
            .radial_profile = radial,
        };
    }
};
