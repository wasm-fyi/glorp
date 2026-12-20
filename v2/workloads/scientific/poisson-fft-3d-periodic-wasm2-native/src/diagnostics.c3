module diagnostics;

import fft3d;
import math_det;
import poisson;

struct PoissonMetrics {
    double electrostatic_energy;
    double field_energy;
    double mehrstellen_residual_l2;
    double max_abs_phi;
    double dipole_moment_z;
    double spectral_shell_low;
    double spectral_shell_high;
}

fn int wrap_idx(int i) @inline {
    return (i + fft3d::N) & (fft3d::N - 1);
}

fn double get_phi(int x, int y, int z) @inline {
    return poisson::g_phi[(wrap_idx(z) * fft3d::N + wrap_idx(y)) * fft3d::N + wrap_idx(x)];
}

fn double get_rho(int x, int y, int z) @inline {
    return poisson::g_rho[(wrap_idx(z) * fft3d::N + wrap_idx(y)) * fft3d::N + wrap_idx(x)];
}

fn PoissonMetrics evaluate_solution(double box_len) {
    int n = fft3d::N;
    double h = box_len / (double)n;
    double dV = h * h * h;
    double inv_6h2 = 1.0 / (6.0 * h * h);
    double inv_12h = 1.0 / (12.0 * h);

    double u_rho_phi = 0.0;
    double u_efield = 0.0;
    double res2 = 0.0;
    double rho2 = 0.0;
    double max_phi = 0.0;
    double dip_z = 0.0;

    for (int z = 0; z < n; z++) {
        double pz = ((double)z + 0.5) * h - 0.5 * box_len;
        for (int y = 0; y < n; y++) {
            for (int x = 0; x < n; x++) {
                double phi_c = get_phi(x, y, z);
                double rho_c = get_rho(x, y, z);
                u_rho_phi += 0.5 * rho_c * phi_c * dV;
                dip_z += pz * rho_c * dV;
                double ap = math_det::fabs(phi_c);
                if (ap > max_phi) max_phi = ap;

                // 4th-order central gradient E = -grad(phi)
                double ex = -(get_phi(x - 2, y, z) - 8.0 * get_phi(x - 1, y, z)
                            + 8.0 * get_phi(x + 1, y, z) - get_phi(x + 2, y, z)) * inv_12h;
                double ey = -(get_phi(x, y - 2, z) - 8.0 * get_phi(x, y - 1, z)
                            + 8.0 * get_phi(x, y + 1, z) - get_phi(x, y + 2, z)) * inv_12h;
                double ez = -(get_phi(x, y, z - 2) - 8.0 * get_phi(x, y, z - 1)
                            + 8.0 * get_phi(x, y, z + 1) - get_phi(x, y, z + 2)) * inv_12h;
                u_efield += 0.5 * (ex * ex + ey * ey + ez * ez) * dV;

                // Direct spatial 19-point Mehrstellen operator residual: L_19 phi + B_19 rho
                double sum_face_phi = get_phi(x - 1, y, z) + get_phi(x + 1, y, z)
                                    + get_phi(x, y - 1, z) + get_phi(x, y + 1, z)
                                    + get_phi(x, y, z - 1) + get_phi(x, y, z + 1);
                double sum_edge_phi = get_phi(x - 1, y - 1, z) + get_phi(x + 1, y - 1, z)
                                    + get_phi(x - 1, y + 1, z) + get_phi(x + 1, y + 1, z)
                                    + get_phi(x - 1, y, z - 1) + get_phi(x + 1, y, z - 1)
                                    + get_phi(x - 1, y, z + 1) + get_phi(x + 1, y, z + 1)
                                    + get_phi(x, y - 1, z - 1) + get_phi(x, y + 1, z - 1)
                                    + get_phi(x, y - 1, z + 1) + get_phi(x, y + 1, z + 1);
                double l19_phi = (2.0 * sum_face_phi + sum_edge_phi - 24.0 * phi_c) * inv_6h2;

                double sum_face_rho = get_rho(x - 1, y, z) + get_rho(x + 1, y, z)
                                    + get_rho(x, y - 1, z) + get_rho(x, y + 1, z)
                                    + get_rho(x, y, z - 1) + get_rho(x, y, z + 1);
                double b19_rho = 0.5 * rho_c + sum_face_rho / 12.0;
                double r = l19_phi + b19_rho;
                res2 += r * r;
                rho2 += rho_c * rho_c;
            }
        }
    }

    // Radial spectral power in g_spec_grid (from solve_periodic)
    double p_low = 0.0;
    double p_high = 0.0;
    for (int kz = 0; kz < n; kz++) {
        int skz = (kz <= fft3d::NH) ? kz : (kz - n);
        for (int ky = 0; ky < n; ky++) {
            int sky = (ky <= fft3d::NH) ? ky : (ky - n);
            int row = (kz * n + ky) * fft3d::NX_SPEC;
            for (int kx = 0; kx < fft3d::NX_SPEC; kx++) {
                double w = (kx == 0 || kx == fft3d::NH) ? 1.0 : 2.0;
                fft3d::Complex c = fft3d::g_spec_grid[row + kx];
                double pwr = w * (c.re * c.re + c.im * c.im);
                int k2 = kx * kx + sky * sky + skz * skz;
                if (k2 > 0 && k2 <= 16) {
                    p_low += pwr;
                } else if (k2 > 16) {
                    p_high += pwr;
                }
            }
        }
    }

    PoissonMetrics m;
    m.electrostatic_energy = u_rho_phi;
    m.field_energy = u_efield;
    m.mehrstellen_residual_l2 = (rho2 > 1e-20) ? math_det::sqrt(res2 / rho2) : 0.0;
    m.max_abs_phi = max_phi;
    m.dipole_moment_z = dip_z;
    m.spectral_shell_low = p_low;
    m.spectral_shell_high = p_high;
    return m;
}
