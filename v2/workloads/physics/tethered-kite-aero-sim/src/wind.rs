use glam::Vec3;

/// Log-law atmospheric boundary layer with Ekman wind veer and deterministic 3D gusts.
/// Coordinate convention: +X downwind, +Y crosswind, +Z altitude (up).
pub struct WindField {
    pub u_ref: f32,
    pub z_ref: f32,
    pub z0: f32,
    pub air_density: f32,
}

impl WindField {
    pub const fn new() -> Self {
        Self {
            u_ref: 13.5, // 13.5 m/s reference wind at 50 m altitude
            z_ref: 50.0,
            z0: 0.08,
            air_density: 1.225,
        }
    }

    #[inline]
    pub fn sample(&self, pos: Vec3, time: f32) -> Vec3 {
        let z = pos.z.max(1.0);
        let shear = libm::logf(z / self.z0) / libm::logf(self.z_ref / self.z0);
        let base_speed = self.u_ref * shear;

        // Subtle Ekman directional veer with altitude
        let veer = 0.06 * ((z - self.z_ref) / 100.0).clamp(-0.5, 1.0);
        let ux = base_speed * libm::cosf(veer);
        let uy = base_speed * libm::sinf(veer);

        // Multi-frequency deterministic Dryden-like spatial/temporal turbulence
        let gx = 0.85 * libm::sinf(0.11 * pos.x + 0.07 * pos.z - 1.4 * time)
            + 0.40 * libm::cosf(0.23 * pos.y - 2.3 * time);
        let gy = 0.70 * libm::cosf(0.09 * pos.x - 0.13 * pos.y + 1.9 * time)
            + 0.30 * libm::sinf(0.19 * pos.z + 2.7 * time);
        let gz = 0.45 * libm::sinf(0.14 * pos.y + 0.08 * pos.x - 1.7 * time);

        Vec3::new(ux + gx, uy + gy, gz)
    }
}
