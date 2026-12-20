const std = @import("std");
const mat = @import("materials.zig");

pub const NX: usize = 32;
pub const NY: usize = 32;
pub const NZ: usize = 20;
pub const N_CELLS: usize = NX * NY * NZ;

// Voxel size in meters (1 mm cubic cells -> huge Fourier numbers at dt = 0.25s!)
pub const DX: f32 = 0.001;
pub const INV_DX2: f32 = 1.0 / (DX * DX);

pub const ThermalGrid = struct {
    temp: []f32,
    rhs: []f32,
    cap: []f32, // volumetric heat capacity (rho * cp)
    q_src: []f32, // volumetric heat generation (W / m^3)
    robin_h: []f32, // convective cooling h / dz on boundary cells
    t_amb: f32,

    // Face conductances multiplied by INV_DX2 (ax[i] couples i and i+1 along X, etc.)
    ax: []f32,
    ay: []f32,
    az: []f32,

    // Scratch vectors for PCG
    r: []f32,
    z: []f32,
    p: []f32,
    ap: []f32,
    diag_inv: []f32,
    temp_bak: []f32,

    kx_cell: []f32,
    ky_cell: []f32,
    kz_cell: []f32,

    pub fn init(alloc: std.mem.Allocator) !ThermalGrid {
        const g = ThermalGrid{
            .temp = try alloc.alloc(f32, N_CELLS),
            .rhs = try alloc.alloc(f32, N_CELLS),
            .cap = try alloc.alloc(f32, N_CELLS),
            .q_src = try alloc.alloc(f32, N_CELLS),
            .robin_h = try alloc.alloc(f32, N_CELLS),
            .t_amb = 298.15,
            .ax = try alloc.alloc(f32, N_CELLS),
            .ay = try alloc.alloc(f32, N_CELLS),
            .az = try alloc.alloc(f32, N_CELLS),
            .r = try alloc.alloc(f32, N_CELLS),
            .z = try alloc.alloc(f32, N_CELLS),
            .p = try alloc.alloc(f32, N_CELLS),
            .ap = try alloc.alloc(f32, N_CELLS),
            .diag_inv = try alloc.alloc(f32, N_CELLS),
            .temp_bak = try alloc.alloc(f32, N_CELLS),
            .kx_cell = try alloc.alloc(f32, N_CELLS),
            .ky_cell = try alloc.alloc(f32, N_CELLS),
            .kz_cell = try alloc.alloc(f32, N_CELLS),
        };
        return g;
    }

    pub inline fn idx(x: usize, y: usize, z: usize) usize {
        return (z * NY + y) * NX + x;
    }

    pub fn buildPackageGeometry(self: *ThermalGrid, enable_cooling: bool, enable_sources: bool) void {
        @memset(self.q_src, 0.0);
        @memset(self.robin_h, 0.0);
        @memset(self.ax, 0.0);
        @memset(self.ay, 0.0);
        @memset(self.az, 0.0);

        for (0..NZ) |z| {
            for (0..NY) |y| {
                for (0..NX) |x| {
                    var mid: mat.MaterialId = .fr4_pcb;
                    if (z >= 4 and z <= 6) {
                        // Silicon die centered in package with copper TSV/vias around perimeter
                        if (x >= 10 and x <= 21 and y >= 10 and y <= 21) {
                            mid = .silicon_die;
                        } else if ((x == 6 or x == 25) and y >= 8 and y <= 23) {
                            mid = .copper_spreader;
                        } else {
                            mid = .fr4_pcb;
                        }
                    } else if (z >= 7 and z <= 8) {
                        // High-anisotropy graphite TIM sheet (kx=450, kz=12)
                        mid = .graphite_tim;
                    } else if (z >= 9 and z <= 12) {
                        // Copper vapor-chamber heat spreader
                        mid = .copper_spreader;
                    } else if (z >= 13) {
                        // Aluminum heatsink base (z=13..14) + alternating fins & air channels (z=15..19)
                        if (z <= 14 or (x % 4) < 2) {
                            mid = .aluminum_heatsink;
                        } else {
                            mid = .air_channel;
                        }
                    }

                    const props = mat.getProps(mid);
                    const id = idx(x, y, z);
                    self.kx_cell[id] = props.kx;
                    self.ky_cell[id] = props.ky;
                    self.kz_cell[id] = props.kz;
                    self.cap[id] = props.vol_cap;
                    self.temp[id] = self.t_amb;

                    // Convective fin cooling on heatsink fin faces and top boundary
                    if (enable_cooling and mid == .aluminum_heatsink and (z == NZ - 1 or (x % 4) == 1)) {
                        self.robin_h[id] = 450.0 / DX; // h_conv = 450 W/(m^2*K)
                    }

                    // Multi-core CPU die hotspots at z = 5
                    if (enable_sources and mid == .silicon_die and z == 5) {
                        if ((x >= 12 and x <= 14 and y >= 12 and y <= 14) or
                            (x >= 17 and x <= 19 and y >= 17 and y <= 19))
                        {
                            self.q_src[id] = 4.5e8; // 450 MW/m^3 localized core power density
                        } else {
                            self.q_src[id] = 6.0e7;
                        }
                    }
                }
            }
        }

        // Precompute harmonic-mean face conductances
        for (0..NZ) |z| {
            for (0..NY) |y| {
                for (0..NX) |x| {
                    const id = idx(x, y, z);
                    if (x + 1 < NX) {
                        self.ax[id] = mat.harmonicMean(self.kx_cell[id], self.kx_cell[id + 1]) * INV_DX2;
                    }
                    if (y + 1 < NY) {
                        self.ay[id] = mat.harmonicMean(self.ky_cell[id], self.ky_cell[id + NX]) * INV_DX2;
                    }
                    if (z + 1 < NZ) {
                        self.az[id] = mat.harmonicMean(self.kz_cell[id], self.kz_cell[id + NX * NY]) * INV_DX2;
                    }
                }
            }
        }
    }
};
