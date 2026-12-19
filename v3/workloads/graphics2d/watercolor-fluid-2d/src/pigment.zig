const std = @import("std");
const paper_mod = @import("paper.zig");
const fluid_mod = @import("fluid.zig");

const W = paper_mod.W;
const H = paper_mod.H;
const CELLS = paper_mod.CELLS;
const U_STRIDE = W + 1;
const Vec4 = paper_mod.Vec4;
const PaperGrid = paper_mod.PaperGrid;
const FluidGrid = fluid_mod.FluidGrid;

pub const NUM_PIGMENTS: usize = 4;

pub const PigmentParams = struct {
    density: f32, // rho: settling rate into paper layer
    staining: f32, // omega: resistance to re-suspension once settled
    granulation: f32, // gamma: valley (1 - h) trapping affinity
    k: [3]f32, // Kubelka-Munk absorption (R, G, B)
    s: [3]f32, // Kubelka-Munk scattering (R, G, B)
};

pub const PALETTE: [NUM_PIGMENTS]PigmentParams = .{
    // 0: Ultramarine Blue (high granulation, medium density, low staining)
    .{
        .density = 0.62,
        .staining = 0.22,
        .granulation = 0.88,
        .k = .{ 0.86, 0.56, 0.08 },
        .s = .{ 0.14, 0.22, 0.72 },
    },
    // 1: Burnt Sienna (high density, high granulation, medium staining)
    .{
        .density = 0.78,
        .staining = 0.44,
        .granulation = 0.72,
        .k = .{ 0.22, 0.76, 1.18 },
        .s = .{ 0.58, 0.26, 0.12 },
    },
    // 2: Quinacridone Rose (low density, low granulation, high staining)
    .{
        .density = 0.30,
        .staining = 0.86,
        .granulation = 0.15,
        .k = .{ 0.14, 1.12, 0.68 },
        .s = .{ 0.42, 0.12, 0.28 },
    },
    // 3: Yellow Ochre (medium density, medium granulation, medium staining)
    .{
        .density = 0.55,
        .staining = 0.40,
        .granulation = 0.52,
        .k = .{ 0.10, 0.34, 1.05 },
        .s = .{ 0.74, 0.60, 0.18 },
    },
};

pub const PigmentState = struct {
    suspended: [NUM_PIGMENTS][]f32,
    suspended_tmp: [NUM_PIGMENTS][]f32,
    deposited: [NUM_PIGMENTS][]f32,
    capillary: [NUM_PIGMENTS][]f32,
    capillary_tmp: [NUM_PIGMENTS][]f32,

    pub fn init(alloc: std.mem.Allocator) !PigmentState {
        var st: PigmentState = undefined;
        for (0..NUM_PIGMENTS) |k| {
            st.suspended[k] = try alloc.alloc(f32, CELLS);
            st.suspended_tmp[k] = try alloc.alloc(f32, CELLS);
            st.deposited[k] = try alloc.alloc(f32, CELLS);
            st.capillary[k] = try alloc.alloc(f32, CELLS);
            st.capillary_tmp[k] = try alloc.alloc(f32, CELLS);
        }
        st.resetAll();
        return st;
    }

    pub fn resetAll(self: *PigmentState) void {
        for (0..NUM_PIGMENTS) |k| {
            @memset(self.suspended[k], 0.0);
            @memset(self.suspended_tmp[k], 0.0);
            @memset(self.deposited[k], 0.0);
            @memset(self.capillary[k], 0.0);
            @memset(self.capillary_tmp[k], 0.0);
        }
    }

    pub fn resetForNextGlaze(self: *PigmentState) void {
        for (0..NUM_PIGMENTS) |k| {
            @memset(self.suspended[k], 0.0);
            @memset(self.suspended_tmp[k], 0.0);
            @memset(self.deposited[k], 0.0);
            @memset(self.capillary[k], 0.0);
            @memset(self.capillary_tmp[k], 0.0);
        }
    }

    /// Conservative upwind flux advection of suspended pigment g_k along (u, v).
    /// Zero-flux across dry boundaries naturally concentrates pigment at the wet edge.
    pub fn advectPigment(self: *PigmentState, fluid: *const FluidGrid, paper: *const PaperGrid, dt: f32) void {
        const dt_safe = std.math.clamp(dt, 0.01, 0.24);

        for (0..NUM_PIGMENTS) |k| {
            const g = self.suspended[k];
            const g_next = self.suspended_tmp[k];

            for (0..H) |y| {
                const row_c = y * W;
                const row_u = y * U_STRIDE;

                for (0..W) |x| {
                    const idx = row_c + x;
                    if (paper.wet_mask[idx] <= 0.01) {
                        g_next[idx] = g[idx];
                        continue;
                    }

                    const gc = g[idx];
                    var net_flux: f32 = 0.0;

                    // Left face
                    if (x > 0 and paper.wet_mask[idx - 1] > 0.01) {
                        const u_l = fluid.u[row_u + x];
                        const flux_l = if (u_l >= 0.0) u_l * g[idx - 1] else u_l * gc;
                        net_flux += flux_l;
                    }
                    // Right face
                    if (x + 1 < W and paper.wet_mask[idx + 1] > 0.01) {
                        const u_r = fluid.u[row_u + x + 1];
                        const flux_r = if (u_r >= 0.0) u_r * gc else u_r * g[idx + 1];
                        net_flux -= flux_r;
                    }
                    // Top face
                    if (y > 0 and paper.wet_mask[(y - 1) * W + x] > 0.01) {
                        const v_u = fluid.v[row_c + x];
                        const flux_u = if (v_u >= 0.0) v_u * g[(y - 1) * W + x] else v_u * gc;
                        net_flux += flux_u;
                    }
                    // Bottom face
                    if (y + 1 < H and paper.wet_mask[(y + 1) * W + x] > 0.01) {
                        const v_d = fluid.v[(y + 1) * W + x];
                        const flux_d = if (v_d >= 0.0) v_d * gc else v_d * g[(y + 1) * W + x];
                        net_flux -= flux_d;
                    }

                    g_next[idx] = std.math.clamp(gc + net_flux * dt_safe, 0.0, 4.5);
                }
            }

            @memcpy(g, g_next);
        }
    }

    /// Curtis Eq. 10: Settling from suspended layer g_k into deposited layer d_k
    /// and re-suspension back into g_k, modulated by paper valleys (1 - h),
    /// fluid speed, density rho, granulation gamma, and staining power omega.
    pub fn transferPigment(self: *PigmentState, fluid: *const FluidGrid, paper: *const PaperGrid, dt: f32) void {
        const half_v: Vec4 = @splat(0.5);
        const one_v: Vec4 = @splat(1.0);
        const zero_v: Vec4 = @splat(0.0);
        const thresh_v: Vec4 = @splat(0.01);
        const dt_v: Vec4 = @splat(dt);
        const max_p: Vec4 = @splat(4.5);

        for (0..NUM_PIGMENTS) |k| {
            const p = PALETTE[k];
            const rho_v: Vec4 = @splat(p.density);
            const one_minus_omega: Vec4 = @splat(1.0 - p.staining);
            const gamma_v: Vec4 = @splat(p.granulation);

            const g = self.suspended[k];
            const d = self.deposited[k];

            for (0..H) |y| {
                const row_c = y * W;
                const row_u = y * U_STRIDE;
                var x: usize = 0;
                while (x < W) : (x += 4) {
                    const idx = row_c + x;
                    const w = paper_mod.load4(paper.wet_mask, idx);
                    const is_wet = w > thresh_v;

                    const uc = (paper_mod.load4(fluid.u, row_u + x) + paper_mod.load4(fluid.u, row_u + x + 1)) * half_v;
                    const vc = (paper_mod.load4(fluid.v, row_c + x) + paper_mod.load4(fluid.v, (y + 1) * W + x)) * half_v;
                    const speed = @sqrt(uc * uc + vc * vc);
                    const speed_norm = @min(one_v, speed * @as(Vec4, @splat(2.0)));

                    const h = paper_mod.load4(paper.height, idx);
                    const valley = one_v - h;

                    const settle_rate = rho_v * (@as(Vec4, @splat(0.30)) + @as(Vec4, @splat(0.70)) * valley * gamma_v) * dt_v;
                    const resuspend_rate = one_minus_omega *
                        (@as(Vec4, @splat(0.12)) + @as(Vec4, @splat(0.88)) * speed_norm) *
                        (@as(Vec4, @splat(0.35)) + @as(Vec4, @splat(0.65)) * h) * dt_v;

                    const gk = paper_mod.load4(g, idx);
                    const dk = paper_mod.load4(d, idx);

                    const down = gk * @min(@as(Vec4, @splat(0.85)), settle_rate);
                    const up = dk * @min(@as(Vec4, @splat(0.85)), resuspend_rate);
                    const delta = down - up;

                    const gk_new = @min(max_p, @max(zero_v, gk - delta));
                    const dk_new = @min(max_p, @max(zero_v, dk + delta));

                    paper_mod.store4(g, idx, @select(f32, is_wet, gk_new, gk));
                    paper_mod.store4(d, idx, @select(f32, is_wet, dk_new, dk));
                }
            }
        }
    }

    /// Capillary pore pigment layer transport and backrun edge accumulation:
    /// suspended pigment enters capillary pores, diffuses gently with capillary
    /// wicking, and precipitates along drying contact lines (wet_blur - wet_mask).
    pub fn simulateCapillary(self: *PigmentState, paper: *const PaperGrid, dt: f32) void {
        const dt_safe = std.math.clamp(dt, 0.01, 0.25);

        for (0..NUM_PIGMENTS) |k| {
            const p = PALETTE[k];
            const g = self.suspended[k];
            const d = self.deposited[k];
            const cap = self.capillary[k];
            const cap_tmp = self.capillary_tmp[k];

            // Exchange between suspended water and capillary pore layer
            for (0..CELLS) |i| {
                const sat = paper.pore_sat[i];
                if (sat > 0.05) {
                    const intake = g[i] * (0.14 * sat * (1.0 - 0.3 * p.granulation)) * dt_safe;
                    g[i] = @max(@as(f32, 0.0), g[i] - intake);
                    cap[i] = std.math.clamp(cap[i] + intake, 0.0, 3.5);
                }

                // Backrun edge accumulation along drying perimeter
                const edge_band = @max(@as(f32, 0.0), paper.wet_mask[i] * (1.0 - paper.wet_blur[i]));
                if (edge_band > 0.02) {
                    const ring_deposit = (cap[i] * 0.45 + g[i] * 0.18) * edge_band * dt_safe;
                    const take_cap = @min(cap[i], ring_deposit * 0.65);
                    const take_g = @min(g[i], ring_deposit * 0.35);
                    cap[i] -= take_cap;
                    g[i] -= take_g;
                    d[i] = std.math.clamp(d[i] + take_cap + take_g, 0.0, 4.5);
                }
            }

            // Diffuse capillary pigment into active wetted neighbors
            for (0..H) |y| {
                const ym = if (y > 0) y - 1 else 0;
                const yp = if (y + 1 < H) y + 1 else H - 1;
                for (0..W) |x| {
                    const xm = if (x > 0) x - 1 else 0;
                    const xp = if (x + 1 < W) x + 1 else W - 1;
                    const idx = y * W + x;
                    if (paper.pore_sat[idx] <= 0.10) {
                        cap_tmp[idx] = cap[idx];
                        continue;
                    }
                    const c0 = cap[idx];
                    const avg = 0.25 * (cap[y * W + xm] + cap[y * W + xp] + cap[ym * W + x] + cap[yp * W + x]);
                    const diff_coeff = 0.18 * (1.0 - 0.5 * p.staining) * dt_safe;
                    cap_tmp[idx] = std.math.clamp(c0 + (avg - c0) * diff_coeff, 0.0, 3.5);
                }
            }

            @memcpy(cap, cap_tmp);
        }
    }

    /// Final drying pass for a glaze: deposits remaining suspended and capillary
    /// pigment into permanent deposited layer modulated by paper fiber valleys.
    pub fn dryGlaze(self: *PigmentState, paper: *const PaperGrid) void {
        for (0..NUM_PIGMENTS) |k| {
            const p = PALETTE[k];
            const g = self.suspended[k];
            const cap = self.capillary[k];
            const d = self.deposited[k];

            for (0..CELLS) |i| {
                const valley_weight = 1.0 - 0.25 * p.granulation * paper.height[i];
                const rem = (g[i] * 0.82 + cap[i] * 0.94) * valley_weight;
                d[i] = std.math.clamp(d[i] + rem, 0.0, 5.0);
                g[i] = 0.0;
                cap[i] = 0.0;
            }
        }
    }
};
