use glam::Vec3;

#[derive(Clone, Copy)]
pub struct VortexRing {
    pub corners: [Vec3; 4], // p0 (LE-in), p1 (LE-out), p2 (TE-out), p3 (TE-in)
    pub collocation: Vec3,
    pub normal: Vec3,
    pub chord_vec: Vec3,
    pub span_vec: Vec3,
    pub area: f32,
    pub gamma: f32,
    pub prev_gamma: f32,
    pub cp_upper: f32,
    pub cavity_frac: f32,
}

pub struct HydrofoilMesh {
    pub n_span: usize,
    pub n_chord: usize,
    pub panels: Vec<VortexRing>,
    pub te_nodes: Vec<Vec3>, // n_span + 1 trailing-edge wake shedding points
    pub mean_chord: f32,
}

/// Builds a swept, tapered, cambered America's Cup AC75-style T-foil wing
/// with `n_span` spanwise stations and `n_chord` chordwise panels.
pub fn build_hydrofoil_mesh(
    n_span: usize,
    n_chord: usize,
    span: f32,
    root_chord: f32,
    tip_chord: f32,
    sweep_deg: f32,
    dihedral_deg: f32,
    camber: f32,
) -> HydrofoilMesh {
    let sweep_tan = libm::tanf(sweep_deg.to_radians());
    let dihed_tan = libm::tanf(dihedral_deg.to_radians());
    let half_span = 0.5 * span;

    // Grid of panel ring corners: (n_span + 1) x (n_chord + 1)
    let stride = n_chord + 1;
    let mut grid = vec![Vec3::ZERO; (n_span + 1) * stride];

    for is in 0..=n_span {
        let eta = (is as f32) / (n_span as f32) * 2.0 - 1.0; // -1 .. +1
        let abs_eta = eta.abs();
        let y = eta * half_span;
        let chord = root_chord + (tip_chord - root_chord) * abs_eta;
        let x_le = abs_eta * half_span * sweep_tan;
        let z_dihed = abs_eta * half_span * dihed_tan;

        for ic in 0..=n_chord {
            // Vortex ring LE sits at 1/4 panel chord offset (standard Katz & Plotkin)
            let xi = ((ic as f32) + 0.25) / (n_chord as f32);
            let xi_clamp = xi.min(1.0);
            let x = x_le + xi * chord;
            // Parabolic NACA-style camber line z(xi) = 4 * camber * xi * (1 - xi) * chord
            let z = z_dihed + 4.0 * camber * xi_clamp * (1.0 - xi_clamp) * chord;
            grid[is * stride + ic] = Vec3::new(x, y, z);
        }
    }

    let mut panels = Vec::with_capacity(n_span * n_chord);
    for is in 0..n_span {
        for ic in 0..n_chord {
            let p0 = grid[is * stride + ic];
            let p1 = grid[(is + 1) * stride + ic];
            let p2 = grid[(is + 1) * stride + (ic + 1)];
            let p3 = grid[is * stride + (ic + 1)];

            let diag1 = p2 - p0;
            let diag2 = p3 - p1;
            let cross = diag1.cross(diag2);
            let area = 0.5 * cross.length();
            let normal = if area > 1e-12 {
                cross.normalize()
            } else {
                Vec3::Z
            };
            // Ensure normal points +Z (suction/lift side)
            let normal = if normal.z < 0.0 { -normal } else { normal };

            // Collocation point at 3/4 panel chord (center of bound-vortex ring)
            let le_mid = 0.5 * (p0 + p1);
            let te_mid = 0.5 * (p3 + p2);
            let collocation = 0.5 * (le_mid + te_mid);
            let chord_vec = te_mid - le_mid;
            let span_vec = 0.5 * ((p1 - p0) + (p2 - p3));

            panels.push(VortexRing {
                corners: [p0, p1, p2, p3],
                collocation,
                normal,
                chord_vec,
                span_vec,
                area,
                gamma: 0.0,
                prev_gamma: 0.0,
                cp_upper: 0.0,
                cavity_frac: 0.0,
            });
        }
    }

    let mut te_nodes = Vec::with_capacity(n_span + 1);
    for is in 0..=n_span {
        let eta = (is as f32) / (n_span as f32) * 2.0 - 1.0;
        let abs_eta = eta.abs();
        let y = eta * half_span;
        let chord = root_chord + (tip_chord - root_chord) * abs_eta;
        let x_te = abs_eta * half_span * sweep_tan + chord;
        let z_te = abs_eta * half_span * dihed_tan;
        te_nodes.push(Vec3::new(x_te, y, z_te));
    }

    HydrofoilMesh {
        n_span,
        n_chord,
        panels,
        te_nodes,
        mean_chord: 0.5 * (root_chord + tip_chord),
    }
}
