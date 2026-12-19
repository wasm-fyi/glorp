use nalgebra::{SMatrix, SVector};

pub trait StiffOdeSystem<const N: usize> {
    fn rhs(&self, y: &SVector<f64, N>) -> SVector<f64, N>;
    fn jacobian(&self, y: &SVector<f64, N>) -> SMatrix<f64, N, N>;
}

/// Classic 3-species Robertson stiff chemical kinetics problem:
/// y0' = -0.04*y0 + 1e4*y1*y2
/// y1' =  0.04*y0 - 1e4*y1*y2 - 3e7*y1^2
/// y2' =  3e7*y1^2
pub struct RobertsonSystem;

impl StiffOdeSystem<3> for RobertsonSystem {
    #[inline]
    fn rhs(&self, y: &SVector<f64, 3>) -> SVector<f64, 3> {
        let y0 = y[0];
        let y1 = y[1];
        let y2 = y[2];
        let r1 = 0.04 * y0;
        let r2 = 1.0e4 * y1 * y2;
        let r3 = 3.0e7 * y1 * y1;
        SVector::<f64, 3>::new(-r1 + r2, r1 - r2 - r3, r3)
    }

    #[inline]
    fn jacobian(&self, y: &SVector<f64, 3>) -> SMatrix<f64, 3, 3> {
        let y1 = y[1];
        let y2 = y[2];
        SMatrix::<f64, 3, 3>::new(
            -0.04, 1.0e4 * y2, 1.0e4 * y1,
            0.04, -1.0e4 * y2 - 6.0e7 * y1, -1.0e4 * y1,
            0.0, 6.0e7 * y1, 0.0,
        )
    }
}

/// 6-state stiff H2-O2 combustion kinetics model:
/// States: [H2, O2, H, OH, H2O, T_norm] where T_norm = T / 1000 K.
/// Features nonlinear Arrhenius branching, radical recombination, and exothermic heat release.
pub struct CombustionSystem {
    pub heat_loss: f64,
    pub t_amb: f64,
}

impl CombustionSystem {
    #[inline]
    fn rates(&self, y: &SVector<f64, 6>) -> (f64, f64, f64, f64) {
        let h2 = y[0].max(0.0);
        let o2 = y[1].max(0.0);
        let h = y[2].max(0.0);
        let oh = y[3].max(0.0);
        let t = y[5].clamp(0.4, 4.5);

        // Arrhenius rates: k = A * exp(-E / t)
        let k1 = 1.8e5 * libm::exp(-6.2 / t); // H2 + O2 -> 2 OH (initiation)
        let k2 = 4.2e6 * libm::exp(-4.1 / t); // H + O2 -> OH + O_eff (chain branching)
        let k3 = 8.5e6 * libm::exp(-1.6 / t); // OH + H2 -> H2O + H (propagation)
        let k4 = 3.5e6;                       // H + OH + M -> H2O (fast 3-body termination)

        let w1 = k1 * h2 * o2;
        let w2 = k2 * h * o2;
        let w3 = k3 * oh * h2;
        let w4 = k4 * h * oh;
        (w1, w2, w3, w4)
    }
}

impl StiffOdeSystem<6> for CombustionSystem {
    fn rhs(&self, y: &SVector<f64, 6>) -> SVector<f64, 6> {
        let (w1, w2, w3, w4) = self.rates(y);
        let dh2 = -w1 - w3;
        let do2 = -w1 - 0.5 * w2;
        let dh = w2 + w3 - w4;
        let doh = 2.0 * w1 + w2 - w3 - w4;
        let dh2o = w3 + w4;
        let dt = 0.65 * w3 + 1.15 * w4 - 0.20 * w1 - self.heat_loss * (y[5] - self.t_amb);
        SVector::<f64, 6>::new(dh2, do2, dh, doh, dh2o, dt)
    }

    fn jacobian(&self, y: &SVector<f64, 6>) -> SMatrix<f64, 6, 6> {
        // Finite-difference Jacobian with central scaling for exact stiffness capture
        let mut j = SMatrix::<f64, 6, 6>::zeros();
        let f0 = self.rhs(y);
        for col in 0..6 {
            let eps = 1.0e-7 * (1.0 + libm::fabs(y[col]));
            let mut yp = *y;
            yp[col] += eps;
            let fp = self.rhs(&yp);
            let df = (fp - f0) / eps;
            for row in 0..6 {
                j[(row, col)] = df[row];
            }
        }
        j
    }
}

/// 8-state coupled Oregonator (Belousov-Zhabotinsky) stiff chemical oscillator ring.
pub struct OregonatorRingSystem {
    pub eps: f64,
    pub q: f64,
    pub f: f64,
    pub coupling: f64,
}

impl StiffOdeSystem<8> for OregonatorRingSystem {
    fn rhs(&self, y: &SVector<f64, 8>) -> SVector<f64, 8> {
        let mut dy = SVector::<f64, 8>::zeros();
        for cell in 0..4 {
            let x = y[2 * cell];
            let z = y[2 * cell + 1];
            let x_next = y[2 * ((cell + 1) % 4)];
            let x_prev = y[2 * ((cell + 3) % 4)];
            dy[2 * cell] = (self.q * z - x * z + x * (1.0 - x)) / self.eps
                + self.coupling * (x_next + x_prev - 2.0 * x);
            dy[2 * cell + 1] = self.f * x - z;
        }
        dy
    }

    fn jacobian(&self, y: &SVector<f64, 8>) -> SMatrix<f64, 8, 8> {
        let mut j = SMatrix::<f64, 8, 8>::zeros();
        for cell in 0..4 {
            let ix = 2 * cell;
            let iz = ix + 1;
            let x = y[ix];
            let z = y[iz];
            let ix_next = 2 * ((cell + 1) % 4);
            let ix_prev = 2 * ((cell + 3) % 4);

            j[(ix, ix)] = (-z + 1.0 - 2.0 * x) / self.eps - 2.0 * self.coupling;
            j[(ix, iz)] = (self.q - x) / self.eps;
            j[(ix, ix_next)] += self.coupling;
            j[(ix, ix_prev)] += self.coupling;
            j[(iz, ix)] = self.f;
            j[(iz, iz)] = -1.0;
        }
        j
    }
}
