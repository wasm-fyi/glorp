/// Passive 2nd-Order Digital Impedance Filter (DIF) Bank for Frequency-Dependent Walls.
///
/// Each acoustic surface material is modeled by a continuous-time passive RLC + porous
/// admittance:
///     Y(s) = G_inf + (s / L) / (s^2 + (R / L) * s + 1 / (L * C))
/// discretized via the bilinear transform (Tustin mapping s -> 2*(1 - z^-1)/(1 + z^-1))
/// into a strictly positive-real 2nd-order IIR admittance filter:
///     Y(z) = (b0 + b1 * z^-1 + b2 * z^-2) / (1 + a1 * z^-1 + a2 * z^-2)
/// Guaranteed passive (Re(Y(e^{j*omega})) >= 0 for all omega) so 3D FDTD energy never blows up.

#[derive(Clone, Copy)]
pub struct ImpedanceFilter {
    pub b0: f32,
    pub b1: f32,
    pub b2: f32,
    pub a1: f32,
    pub a2: f32,
}

impl ImpedanceFilter {
    /// Construct a guaranteed-passive 2nd-order digital admittance filter from physical
    /// normalized surface parameters:
    ///   g_inf  : broadband porous conductance (>= 0)
    ///   r_res  : resonant damping resistance (> 0)
    ///   l_mass : surface inertance / acoustic mass (> 0)
    ///   c_comp : cavity compliance (> 0)
    pub fn from_rlc_porous(g_inf: f32, r_res: f32, l_mass: f32, c_comp: f32) -> Self {
        // Bilinear transform with normalized sample period T = 1 (c_bilin = 2.0):
        // Denom D(z) = (4*L + 2*R + 1/C) + (2/C - 8*L) z^-1 + (4*L - 2*R + 1/C) z^-2
        // Numer of RLC branch N_rlc(z) = 2 - 2 z^-2
        let inv_c = 1.0 / c_comp;
        let d0 = 4.0 * l_mass + 2.0 * r_res + inv_c;
        let d1 = 2.0 * inv_c - 8.0 * l_mass;
        let d2 = 4.0 * l_mass - 2.0 * r_res + inv_c;

        let inv_d0 = 1.0 / d0;
        let a1 = d1 * inv_d0;
        let a2 = d2 * inv_d0;

        // Combine broadband porous conductance G_inf with resonant RLC admittance:
        // Y(z) = G_inf + (2 - 2 z^-2) / D(z) = ((G_inf*d0 + 2) + (G_inf*d1) z^-1 + (G_inf*d2 - 2) z^-2) / D(z)
        let b0 = (g_inf * d0 + 2.0) * inv_d0;
        let b1 = (g_inf * d1) * inv_d0;
        let b2 = (g_inf * d2 - 2.0) * inv_d0;

        ImpedanceFilter { b0, b1, b2, a1, a2 }
    }
}

pub struct MaterialBank {
    pub filters: [ImpedanceFilter; 6],
}

impl MaterialBank {
    pub fn acoustic_room_materials() -> Self {
        MaterialBank {
            filters: [
                // 0: Concrete floor — hard, low broadband absorption (alpha ~ 0.04)
                ImpedanceFilter::from_rlc_porous(0.010, 40.0, 12.0, 0.04),
                // 1: Mineral-fiber acoustic ceiling — strong mid-high frequency porous absorption
                ImpedanceFilter::from_rlc_porous(0.220, 4.5, 1.4, 0.18),
                // 2: Heavy pleated velvet curtain — broadband porous + mid-band cavity resonance
                ImpedanceFilter::from_rlc_porous(0.320, 3.2, 0.9, 0.35),
                // 3: Wood resonant wall panel — low-mid panel resonance, reflective highs
                ImpedanceFilter::from_rlc_porous(0.045, 5.5, 4.2, 0.28),
                // 4: Double-glazed glass window — low-frequency diaphragm loss, hard highs
                ImpedanceFilter::from_rlc_porous(0.025, 8.0, 6.5, 0.40),
                // 5: Diffraction baffle — semi-rigid damped partition edge
                ImpedanceFilter::from_rlc_porous(0.060, 10.0, 3.0, 0.12),
            ],
        }
    }

    #[inline(always)]
    pub fn get(&self, mat_id: i8) -> ImpedanceFilter {
        let idx = (mat_id as isize).clamp(0, 5) as usize;
        self.filters[idx]
    }
}
