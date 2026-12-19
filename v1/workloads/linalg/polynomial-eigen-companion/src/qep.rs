use nalgebra::DMatrix;

pub struct QuadraticEigenProblem {
    pub n: usize,
    pub m: DMatrix<f64>,
    pub c: DMatrix<f64>,
    pub k: DMatrix<f64>,
}

pub struct CompanionPencil {
    pub a: DMatrix<f64>,
    pub b: DMatrix<f64>,
    pub alpha_scale: f64,
}

#[derive(Clone, Copy)]
pub struct SplitMix64 {
    state: u64,
}

impl SplitMix64 {
    pub fn new(seed: u64) -> Self {
        Self { state: seed }
    }

    #[inline]
    pub fn next_u64(&mut self) -> u64 {
        self.state = self.state.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.state;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }

    #[inline]
    pub fn next_signed(&mut self) -> f64 {
        let u = self.next_u64() >> 11;
        2.0 * ((u as f64) * (1.0 / 9007199254740992.0)) - 1.0
    }
}

/// Builds a multi-DOF damped spring-mass-dashpot + gyroscopic structural vibration model.
pub fn build_damped_chain_qep(n: usize, seed: u64) -> QuadraticEigenProblem {
    let mut rng = SplitMix64::new(seed);
    let mut m = DMatrix::<f64>::zeros(n, n);
    let mut c = DMatrix::<f64>::zeros(n, n);
    let mut k = DMatrix::<f64>::zeros(n, n);

    for i in 0..n {
        m[(i, i)] = 2.0 + 0.35 * (i as f64) + 0.1 * rng.next_signed();
        if i + 1 < n {
            let coup = 0.08 + 0.02 * rng.next_signed();
            m[(i, i + 1)] = coup;
            m[(i + 1, i)] = coup;
        }
    }

    // Tridiagonal + next-nearest neighbor structural stiffness K (SPD)
    for i in 0..n {
        let k_gnd = 18.0 + 2.5 * ((i % 3) as f64);
        k[(i, i)] += k_gnd;
        if i + 1 < n {
            let kij = 26.0 + 4.0 * rng.next_signed().abs();
            k[(i, i)] += kij;
            k[(i + 1, i + 1)] += kij;
            k[(i, i + 1)] -= kij;
            k[(i + 1, i)] -= kij;
        }
        if i + 2 < n {
            let k2 = 3.5 + 0.5 * rng.next_signed().abs();
            k[(i, i)] += k2;
            k[(i + 2, i + 2)] += k2;
            k[(i, i + 2)] -= k2;
            k[(i + 2, i)] -= k2;
        }
    }

    // Non-proportional Rayleigh + localized viscous dampers + gyroscopic skew term
    for i in 0..n {
        for j in 0..n {
            c[(i, j)] = 0.12 * m[(i, j)] + 0.035 * k[(i, j)];
        }
        if i % 3 == 1 {
            c[(i, i)] += 1.4;
        }
        if i + 1 < n {
            let gyro = 0.45 * (1.0 + 0.2 * rng.next_signed());
            c[(i, i + 1)] += gyro;
            c[(i + 1, i)] -= gyro;
        }
    }

    QuadraticEigenProblem { n, m, c, k }
}

/// Builds a 2D structural portal/truss finite-element QEP with dense modal coupling.
pub fn build_truss_frame_qep(n: usize, seed: u64) -> QuadraticEigenProblem {
    let mut rng = SplitMix64::new(seed);
    let mut m = DMatrix::<f64>::zeros(n, n);
    let mut c = DMatrix::<f64>::zeros(n, n);

    for i in 0..n {
        m[(i, i)] = 1.5 + 0.2 * ((i % 4) as f64);
    }

    // Build K = B^T * B + diag_anchor for guaranteed positive definiteness and rich bandwidth
    let mut b = DMatrix::<f64>::zeros(n, n);
    for i in 0..n {
        b[(i, i)] = 4.5 + 0.3 * (i as f64);
        if i + 1 < n {
            b[(i, i + 1)] = -1.8 + 0.2 * rng.next_signed();
        }
        if i + 3 < n {
            b[(i, i + 3)] = -0.9 + 0.15 * rng.next_signed();
        }
    }
    let mut k = b.transpose() * &b;
    for i in 0..n {
        k[(i, i)] += 5.0;
    }

    for i in 0..n {
        c[(i, i)] = 0.35 * m[(i, i)] + 0.025 * k[(i, i)];
        if i + 1 < n {
            let damp = 0.22;
            c[(i, i + 1)] -= damp;
            c[(i + 1, i)] -= damp;
        }
        if i + 2 < n {
            let gyro = 0.32 * rng.next_signed();
            c[(i, i + 2)] += gyro;
            c[(i + 2, i)] -= gyro;
        }
    }

    QuadraticEigenProblem { n, m, c, k }
}

/// Builds a QEP with rank-deficient mass matrix M (2 static condensation DOFs) -> infinite eigenvalues.
pub fn build_singular_mass_qep(n: usize, seed: u64) -> QuadraticEigenProblem {
    let mut qep = build_damped_chain_qep(n, seed);
    // Zero out rows/cols of M for the last two massless DOFs
    for dof in (n - 2)..n {
        for j in 0..n {
            qep.m[(dof, j)] = 0.0;
            qep.m[(j, dof)] = 0.0;
        }
        // Keep nonzero damping or stiffness coupling so pencil remains regular
        qep.c[(dof, dof)] += 0.85;
    }
    qep
}

/// Constructs Tisseur-Higham optimally scaled first companion linearization:
///   A z = mu B z,  lambda = alpha * mu
/// where A = [[0, I], [-K_s, -C_s]], B = [[I, 0], [0, M_s]],
/// M_s = alpha^2 * M, C_s = alpha * C, K_s = K, alpha = sqrt(||K||_F / ||M||_F).
pub fn build_companion_pencil(qep: &QuadraticEigenProblem) -> CompanionPencil {
    let n = qep.n;
    let m_norm = qep.m.norm();
    let k_norm = qep.k.norm();
    let alpha_scale = if m_norm > 1.0e-18 {
        libm::sqrt(k_norm / m_norm)
    } else {
        1.0
    };

    let two_n = 2 * n;
    let mut a = DMatrix::<f64>::zeros(two_n, two_n);
    let mut b = DMatrix::<f64>::zeros(two_n, two_n);

    // Top-right block of A is I_n; top-left block of B is I_n
    for i in 0..n {
        a[(i, n + i)] = 1.0;
        b[(i, i)] = 1.0;
    }

    // Bottom blocks: A[n.., 0..n] = -K, A[n.., n..] = -alpha * C, B[n.., n..] = alpha^2 * M
    let alpha2 = alpha_scale * alpha_scale;
    for i in 0..n {
        for j in 0..n {
            a[(n + i, j)] = -qep.k[(i, j)];
            a[(n + i, n + j)] = -alpha_scale * qep.c[(i, j)];
            b[(n + i, n + j)] = alpha2 * qep.m[(i, j)];
        }
    }

    CompanionPencil { a, b, alpha_scale }
}
