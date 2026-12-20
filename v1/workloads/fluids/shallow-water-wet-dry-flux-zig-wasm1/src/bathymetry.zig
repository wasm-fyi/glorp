const std = @import("std");

pub const NX: usize = 64;
pub const NY: usize = 64;
pub const NCELLS: usize = NX * NY;
pub const DX: f32 = 10.0; // 10m grid spacing (640m x 640m domain)
pub const GRAV: f32 = 9.81;

pub fn buildCoastalBathymetry(z: *[NCELLS]f32) void {
    for (0..NY) |y| {
        const fy = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(NY - 1));
        for (0..NX) |x| {
            const fx = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(NX - 1));
            // Sloping seabed rising into dry coastal terrace + estuarine channel + dry island ridge
            var bed: f32 = -4.0 + 9.2 * fx;
            // Carve a tidal channel near y = 0.5
            const dy = fy - 0.5;
            const channel = 2.6 * @exp(-(dy * dy) / 0.015);
            bed -= channel * (0.4 + 0.6 * fx);
            // Coastal barrier ridge / island near x = 0.42
            const dx_isl = fx - 0.42;
            const dy_isl = fy - 0.25;
            const island = 3.8 * @exp(-(dx_isl * dx_isl) / 0.008 - (dy_isl * dy_isl) / 0.02);
            // Subtle sandbars
            const bars = 0.35 * @sin(fx * 18.85) * @cos(fy * 12.56);
            z[y * NX + x] = bed + island + bars;
        }
    }
}

pub fn buildFloodplainBathymetry(z: *[NCELLS]f32) void {
    for (0..NY) |y| {
        const fy = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(NY - 1));
        for (0..NX) |x| {
            const fx = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(NX - 1));
            // Gently sloping valley floor with levees and urban building pads
            var bed: f32 = 3.5 * (1.0 - fx) + 2.2 * (fy - 0.5) * (fy - 0.5);
            if (x >= 28 and x <= 32 and (y < 24 or y > 40)) {
                bed += 4.5; // breached levee wall with central gap
            }
            if ((x >= 40 and x <= 44 and y >= 22 and y <= 26) or
                (x >= 44 and x <= 48 and y >= 36 and y <= 40))
            {
                bed += 3.0; // elevated pads
            }
            z[y * NX + x] = bed;
        }
    }
}
