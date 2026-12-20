// Nonlinear cambered airfoil section polar LUT (NACA 2412-inspired)
// spanning -20 deg to +28 deg in 2-degree increments, capturing linear lift,
// stall roll-over, post-stall lift drop, and parasitic/separation drag rise.

const LUT_LEN: usize = 25;
const ALPHA_MIN_DEG: f64 = -20.0;
const ALPHA_STEP_DEG: f64 = 2.0;

// Cl(alpha) at alpha = -20, -18, ..., +28 deg
const CL_LUT = [LUT_LEN]f64{
    -0.86, -0.92, -1.04, -1.12, -1.02, // -20 .. -12
    -0.84, -0.63, -0.42, -0.21,  0.00, // -10 .. -2
     0.22,  0.44,  0.66,  0.88,  1.09, //   0 .. +8
     1.29,  1.45,  1.54,  1.48,  1.26, // +10 .. +18 (stall peak ~14-15 deg)
     1.04,  0.94,  0.92,  0.95,  0.98, // +20 .. +28 (post-stall trough & recovery)
};

// Cd(alpha) at alpha = -20, -18, ..., +28 deg
const CD_LUT = [LUT_LEN]f64{
    0.190, 0.145, 0.095, 0.048, 0.026, // -20 .. -12
    0.017, 0.012, 0.009, 0.007, 0.006, // -10 .. -2
    0.006, 0.007, 0.009, 0.012, 0.017, //   0 .. +8
    0.025, 0.038, 0.062, 0.115, 0.185, // +10 .. +18
    0.265, 0.340, 0.410, 0.475, 0.540, // +20 .. +28
};

pub const PolarSample = struct {
    cl: f64,
    cd: f64,
};

pub fn samplePolar(alpha_rad: f64) PolarSample {
    const deg = alpha_rad * (180.0 / 3.14159265358979323846);
    const pos = (deg - ALPHA_MIN_DEG) / ALPHA_STEP_DEG;
    if (pos <= 0.0) {
        return .{ .cl = CL_LUT[0], .cd = CD_LUT[0] };
    }
    const max_idx = @as(f64, @floatFromInt(LUT_LEN - 1));
    if (pos >= max_idx) {
        return .{ .cl = CL_LUT[LUT_LEN - 1], .cd = CD_LUT[LUT_LEN - 1] };
    }
    const idx = @as(usize, @intFromFloat(pos));
    const t = pos - @as(f64, @floatFromInt(idx));
    const cl = CL_LUT[idx] + t * (CL_LUT[idx + 1] - CL_LUT[idx]);
    const cd = CD_LUT[idx] + t * (CD_LUT[idx + 1] - CD_LUT[idx]);
    return .{ .cl = cl, .cd = cd };
}
