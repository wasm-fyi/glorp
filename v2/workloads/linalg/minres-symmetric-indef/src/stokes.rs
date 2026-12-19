use alloc::vec;
use alloc::vec::Vec;

use crate::simd_csr::CsrMatrix;

pub struct StokesSystem {
    pub a: CsrMatrix,
    pub rhs: Vec<f64>,
    pub m_inv_diag: Vec<f64>,
    pub n_u: usize,
    pub n_p: usize,
}

#[inline]
fn viscosity(nu_base: f64, x: f64, y: f64) -> f64 {
    nu_base * (1.0 + 0.35 * libm::sin(3.14159265 * x) * libm::cos(3.14159265 * y))
}

fn add_sym_edge(
    triplets: &mut Vec<(usize, usize, f64)>,
    diag_u: &mut [f64],
    a: usize,
    b: usize,
    w: f64,
) {
    triplets.push((a, b, -w));
    triplets.push((b, a, -w));
    diag_u[a] += w;
    diag_u[b] += w;
}

/// Builds a 2D MAC-grid symmetric indefinite Stokes saddle-point system:
///   [ K   B^T ] [ u ] = [ f ]
///   [ B    0  ] [ p ]   [ 0 ]
/// on an nx x ny grid with symmetric variable-viscosity Laplacian K and zero-mean pinned pressure.
pub fn build_stokes_mac(nx: usize, ny: usize, nu_base: f64, lid_amp: f64) -> StokesSystem {
    let hx = 1.0 / (nx as f64);
    let hy = 1.0 / (ny as f64);
    let inv_hx2 = 1.0 / (hx * hx);
    let inv_hy2 = 1.0 / (hy * hy);

    let n_ux = (nx - 1) * ny;
    let n_uy = nx * (ny - 1);
    let n_u = n_ux + n_uy;
    let n_p = nx * ny - 1;
    let total_n = n_u + n_p;

    let mut triplets: Vec<(usize, usize, f64)> = Vec::new();
    let mut rhs = vec![0.0; total_n];
    let mut diag_u = vec![0.0; n_u];

    let ux_idx = |i: usize, j: usize| -> usize { j * (nx - 1) + i };
    let uy_idx = |i: usize, j: usize| -> usize { n_ux + j * nx + i };
    let p_idx = |i: usize, j: usize| -> Option<usize> {
        let id = j * nx + i;
        if id + 1 < nx * ny {
            Some(n_u + id)
        } else {
            None
        }
    };

    // Symmetric u_x stiffness K_x (fluxes across x-edges and y-edges)
    for j in 0..ny {
        let y_pos = (j as f64 + 0.5) * hy;
        for i in 0..(nx - 1) {
            let row = ux_idx(i, j);
            let x_pos = ((i + 1) as f64) * hx;
            let nu_here = viscosity(nu_base, x_pos, y_pos);

            // Coupling to right u_x neighbor (i+1, j)
            if i + 2 < nx {
                let nu_mid = viscosity(nu_base, ((i + 1) as f64 + 0.5) * hx, y_pos);
                add_sym_edge(&mut triplets, &mut diag_u, row, ux_idx(i + 1, j), nu_mid * inv_hx2);
            } else {
                diag_u[row] += nu_here * inv_hx2;
            }
            if i == 0 {
                diag_u[row] += nu_here * inv_hx2;
            }

            // Coupling to top u_x neighbor (i, j+1)
            if j + 1 < ny {
                let nu_mid = viscosity(nu_base, x_pos, ((j + 1) as f64) * hy);
                add_sym_edge(&mut triplets, &mut diag_u, row, ux_idx(i, j + 1), nu_mid * inv_hy2);
            }
            // Dirichlet boundary walls at j==0 and j==ny-1
            if j == 0 {
                diag_u[row] += 2.0 * nu_here * inv_hy2;
            }
            if j == ny - 1 {
                diag_u[row] += 2.0 * nu_here * inv_hy2;
                rhs[row] += 2.0 * lid_amp * nu_here * inv_hy2 * (1.0 + 0.2 * libm::sin(6.2831853 * x_pos));
            }
            rhs[row] += 0.25 * lid_amp * libm::sin(3.14159265 * y_pos);
        }
    }

    // Symmetric u_y stiffness K_y
    for j in 0..(ny - 1) {
        let y_pos = ((j + 1) as f64) * hy;
        for i in 0..nx {
            let row = uy_idx(i, j);
            let x_pos = (i as f64 + 0.5) * hx;
            let nu_here = viscosity(nu_base, x_pos, y_pos);

            // Coupling to right u_y neighbor (i+1, j)
            if i + 1 < nx {
                let nu_mid = viscosity(nu_base, ((i + 1) as f64) * hx, y_pos);
                add_sym_edge(&mut triplets, &mut diag_u, row, uy_idx(i + 1, j), nu_mid * inv_hx2);
            }
            if i == 0 || i == nx - 1 {
                diag_u[row] += 2.0 * nu_here * inv_hx2;
            }

            // Coupling to top u_y neighbor (i, j+1)
            if j + 2 < ny {
                let nu_mid = viscosity(nu_base, x_pos, ((j + 1) as f64 + 0.5) * hy);
                add_sym_edge(&mut triplets, &mut diag_u, row, uy_idx(i, j + 1), nu_mid * inv_hy2);
            } else {
                diag_u[row] += nu_here * inv_hy2;
            }
            if j == 0 {
                diag_u[row] += nu_here * inv_hy2;
            }
            rhs[row] += 0.15 * lid_amp * libm::cos(3.14159265 * x_pos);
        }
    }

    for i in 0..n_u {
        triplets.push((i, i, diag_u[i]));
    }

    // Divergence constraint B and transpose B^T (exact transpose -> symmetric!)
    for j in 0..ny {
        for i in 0..nx {
            if let Some(p_row) = p_idx(i, j) {
                if i > 0 {
                    let u_col = ux_idx(i - 1, j);
                    let w = -1.0 / hx;
                    triplets.push((p_row, u_col, w));
                    triplets.push((u_col, p_row, w));
                }
                if i + 1 < nx {
                    let u_col = ux_idx(i, j);
                    let w = 1.0 / hx;
                    triplets.push((p_row, u_col, w));
                    triplets.push((u_col, p_row, w));
                }
                if j > 0 {
                    let v_col = uy_idx(i, j - 1);
                    let w = -1.0 / hy;
                    triplets.push((p_row, v_col, w));
                    triplets.push((v_col, p_row, w));
                }
                if j + 1 < ny {
                    let v_col = uy_idx(i, j);
                    let w = 1.0 / hy;
                    triplets.push((p_row, v_col, w));
                    triplets.push((v_col, p_row, w));
                }
            }
        }
    }

    let mut m_inv_diag = vec![0.0; total_n];
    for i in 0..n_u {
        m_inv_diag[i] = 1.0 / diag_u[i];
    }
    let p_precond = nu_base;
    for i in n_u..total_n {
        m_inv_diag[i] = p_precond;
    }

    StokesSystem {
        a: CsrMatrix::from_triplets(total_n, &triplets),
        rhs,
        m_inv_diag,
        n_u,
        n_p,
    }
}

/// Builds a dense-coupled equality-constrained KKT saddle-point system:
///   [ H   C^T ] [ x ] = [ g ]
///   [ C    0  ] [ y ]   [ d ]
pub fn build_kkt_saddle(n_primal: usize, m_eq: usize) -> (CsrMatrix, Vec<f64>, Vec<f64>) {
    let n = n_primal + m_eq;
    let mut triplets = Vec::new();
    let mut rhs = vec![0.0; n];
    let mut m_inv_diag = vec![1.0; n];

    for i in 0..n_primal {
        let diag = 4.5 + 0.1 * ((i % 7) as f64);
        triplets.push((i, i, diag));
        m_inv_diag[i] = 1.0 / diag;
        if i + 1 < n_primal {
            let v = -0.85 + 0.05 * libm::sin(i as f64);
            triplets.push((i, i + 1, v));
            triplets.push((i + 1, i, v));
        }
        if i + 3 < n_primal {
            let v = 0.25;
            triplets.push((i, i + 3, v));
            triplets.push((i + 3, i, v));
        }
        rhs[i] = 1.0 + 0.5 * libm::cos((i as f64) * 0.43);
    }

    for k in 0..m_eq {
        let row = n_primal + k;
        let base_col = (k * n_primal) / m_eq;
        for off in 0..4 {
            let col = (base_col + off * 3) % n_primal;
            let val = if off == 0 {
                1.2
            } else {
                0.45 * libm::sin((k * 7 + off * 13) as f64)
            };
            triplets.push((row, col, val));
            triplets.push((col, row, val));
        }
        rhs[row] = 0.3 * libm::sin((k as f64) * 0.71);
        m_inv_diag[row] = 2.0;
    }

    (CsrMatrix::from_triplets(n, &triplets), rhs, m_inv_diag)
}
