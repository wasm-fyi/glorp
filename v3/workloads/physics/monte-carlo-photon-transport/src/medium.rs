use glam::Vec3;

pub const GRID_N: usize = 12;

#[derive(Clone, Copy)]
pub struct VoxelMedium {
    pub sigma_a: Vec3,
    pub sigma_s: Vec3,
    pub g: f32,
}

pub struct HeterogeneousMedium {
    pub voxels: Vec<VoxelMedium>,
    pub sigma_maj: f32,
}

impl HeterogeneousMedium {
    /// Builds a 12x12x12 participating medium representing a forward-scattering aerosol/reactor core.
    pub fn build() -> Self {
        let mut voxels = Vec::with_capacity(GRID_N * GRID_N * GRID_N);
        let mut max_ext = 0.0f32;

        for z in 0..GRID_N {
            let pz = (z as f32 + 0.5) / GRID_N as f32 * 4.0 - 2.0;
            for y in 0..GRID_N {
                let py = (y as f32 + 0.5) / GRID_N as f32 * 4.0 - 2.0;
                for x in 0..GRID_N {
                    let px = (x as f32 + 0.5) / GRID_N as f32 * 4.0 - 2.0;
                    let r2 = px * px + py * py + pz * pz;
                    let plume = libm::expf(-0.45 * r2);
                    let ripple = 0.5 + 0.5 * libm::sinf(px * 2.1 + py * 1.4) * libm::cosf(pz * 1.8);

                    let sa = Vec3::new(0.06, 0.09, 0.14) * (0.35 + 0.65 * plume);
                    let ss = Vec3::new(0.45, 0.52, 0.62) * (0.25 + 0.95 * plume * ripple);
                    let ext = (sa + ss).max_element();
                    if ext > max_ext {
                        max_ext = ext;
                    }
                    voxels.push(VoxelMedium {
                        sigma_a: sa,
                        sigma_s: ss,
                        g: 0.42 + 0.22 * plume,
                    });
                }
            }
        }

        Self {
            voxels,
            sigma_maj: max_ext * 1.05,
        }
    }

    #[inline]
    pub fn sample_voxel(&self, p: Vec3) -> VoxelMedium {
        let fx = ((p.x + 2.0) * (GRID_N as f32 / 4.0)).clamp(0.0, (GRID_N - 1) as f32) as usize;
        let fy = ((p.y + 2.0) * (GRID_N as f32 / 4.0)).clamp(0.0, (GRID_N - 1) as f32) as usize;
        let fz = ((p.z + 2.0) * (GRID_N as f32 / 4.0)).clamp(0.0, (GRID_N - 1) as f32) as usize;
        self.voxels[(fz * GRID_N + fy) * GRID_N + fx]
    }
}

#[inline]
pub fn henyey_greenstein_pdf(cos_theta: f32, g: f32) -> f32 {
    let g2 = g * g;
    let denom = (1.0 + g2 - 2.0 * g * cos_theta).max(1e-5);
    (1.0 - g2) / (4.0 * core::f32::consts::PI * denom * libm::sqrtf(denom))
}

pub fn sample_henyey_greenstein(wo: Vec3, g: f32, u1: f32, u2: f32) -> Vec3 {
    let cos_theta = if g.abs() < 1e-3 {
        1.0 - 2.0 * u1
    } else {
        let sqr = (1.0 - g * g) / (1.0 - g + 2.0 * g * u1).max(1e-6);
        (1.0 + g * g - sqr * sqr) / (2.0 * g)
    };
    let sin_theta = libm::sqrtf((1.0 - cos_theta * cos_theta).max(0.0));
    let phi = 2.0 * core::f32::consts::PI * u2;

    let (t, b) = make_orthonormal_basis(wo);
    (t * (sin_theta * libm::cosf(phi)) + b * (sin_theta * libm::sinf(phi)) + wo * cos_theta)
        .normalize()
}

#[inline]
pub fn make_orthonormal_basis(n: Vec3) -> (Vec3, Vec3) {
    let sign = if n.z >= 0.0 { 1.0 } else { -1.0 };
    let a = -1.0 / (sign + n.z);
    let b = n.x * n.y * a;
    let t = Vec3::new(1.0 + sign * n.x * n.x * a, sign * b, -sign * n.x);
    let bvec = Vec3::new(b, sign + n.y * n.y * a, -n.y);
    (t, bvec)
}
