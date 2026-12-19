pub const NX: usize = 80;
pub const NY: usize = 40;
pub const CELLS: usize = NX * NY;

pub const CX: [i32; 9] = [0, 1, 0, -1, 0, 1, -1, -1, 1];
pub const CY: [i32; 9] = [0, 0, 1, 0, -1, 1, 1, -1, -1];
pub const CXF: [f32; 9] = [0.0, 1.0, 0.0, -1.0, 0.0, 1.0, -1.0, -1.0, 1.0];
pub const CYF: [f32; 9] = [0.0, 0.0, 1.0, 0.0, -1.0, 1.0, 1.0, -1.0, -1.0];

// Bounce-back opposite direction LUT
pub const OPP: [usize; 9] = [0, 3, 4, 1, 2, 7, 8, 5, 6];

pub const WEIGHTS: [f32; 9] = [
    4.0 / 9.0,
    1.0 / 9.0,
    1.0 / 9.0,
    1.0 / 9.0,
    1.0 / 9.0,
    1.0 / 36.0,
    1.0 / 36.0,
    1.0 / 36.0,
    1.0 / 36.0,
];

#[derive(Clone, Copy)]
pub enum ObstacleGeometry {
    Cylinder,
    TiltedAirfoil,
}

#[inline]
pub fn obstacle_sdf(x: f32, y: f32, geom: ObstacleGeometry) -> f32 {
    match geom {
        ObstacleGeometry::Cylinder => {
            // Sub-cell shifted circular cylinder (center not aligned to lattice nodes)
            let dx = x - 22.37;
            let dy = y - 19.63;
            libm::sqrtf(dx * dx + dy * dy) - 5.35
        }
        ObstacleGeometry::TiltedAirfoil => {
            // Symmetric NACA-0018 foil rotated by 14 degrees at (24.4, 19.8)
            let dx = x - 24.4;
            let dy = y - 19.8;
            let ang = 0.2443461_f32; // ~14 deg
            let c = libm::cosf(ang);
            let s = libm::sinf(ang);
            let lx = dx * c + dy * s;
            let ly = -dx * s + dy * c;
            let chord = 14.0_f32;
            let xi = (lx + 0.35 * chord) / chord;
            if xi < 0.0 {
                return libm::sqrtf(lx * lx + ly * ly) - 0.5;
            }
            if xi > 1.0 {
                let tx = lx - 0.65 * chord;
                return libm::sqrtf(tx * tx + ly * ly) - 0.15;
            }
            // NACA thickness distribution
            let yt = 5.0
                * 0.18
                * chord
                * (0.2969 * libm::sqrtf(xi)
                    - 0.1260 * xi
                    - 0.3516 * xi * xi
                    + 0.2843 * xi * xi * xi
                    - 0.1015 * xi * xi * xi * xi);
            libm::fabsf(ly) - yt.max(0.25)
        }
    }
}
