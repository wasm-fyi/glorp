pub const MaterialId = enum(u8) {
    fr4_pcb = 0,
    silicon_die = 1,
    graphite_tim = 2,
    copper_spreader = 3,
    aluminum_heatsink = 4,
    air_channel = 5,
};

pub const ThermalProps = struct {
    kx: f32, // W / (m * K)
    ky: f32,
    kz: f32,
    vol_cap: f32, // rho * cp in J / (m^3 * K)
};

pub fn getProps(id: MaterialId) ThermalProps {
    return switch (id) {
        .fr4_pcb => .{ .kx = 0.9, .ky = 0.9, .kz = 0.3, .vol_cap = 1.80e6 },
        .silicon_die => .{ .kx = 148.0, .ky = 148.0, .kz = 148.0, .vol_cap = 1.65e6 },
        .graphite_tim => .{ .kx = 450.0, .ky = 450.0, .kz = 12.0, .vol_cap = 1.50e6 },
        .copper_spreader => .{ .kx = 390.0, .ky = 390.0, .kz = 390.0, .vol_cap = 3.45e6 },
        .aluminum_heatsink => .{ .kx = 205.0, .ky = 205.0, .kz = 205.0, .vol_cap = 2.42e6 },
        .air_channel => .{ .kx = 0.03, .ky = 0.03, .kz = 0.03, .vol_cap = 1.20e3 },
    };
}

/// Harmonic mean interface conductivity guarantees continuous heat flux across jumps.
pub inline fn harmonicMean(a: f32, b: f32) f32 {
    const denom = a + b;
    if (denom <= 1e-12) return 0.0;
    return (2.0 * a * b) / denom;
}
