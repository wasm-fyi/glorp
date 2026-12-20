module main;

import diagnostics;
import fft3d;
import math_det;
import poisson;

fn double periodic_delta(double a, double b, double box_len) @inline {
    double d = a - b;
    double half = 0.5 * box_len;
    if (d > half) d -= box_len;
    if (d < -half) d += box_len;
    return d;
}

fn void build_trig_eigenmode_charge(double box_len) {
    int n = fft3d::N;
    double h = box_len / (double)n;
    double k = math_det::TWO_PI / box_len;
    for (int z = 0; z < n; z++) {
        double pz = (double)z * h;
        for (int y = 0; y < n; y++) {
            double py = (double)y * h;
            int off = (z * n + y) * n;
            for (int x = 0; x < n; x++) {
                double px = (double)x * h;
                double m1 = 10.0 * math_det::sin(k * px) * math_det::cos(2.0 * k * py) * math_det::sin(k * pz);
                double m2 = 6.0 * math_det::cos(3.0 * k * px) * math_det::sin(k * py) * math_det::cos(2.0 * k * pz);
                poisson::g_rho[off + x] = m1 + m2;
            }
        }
    }
}

fn void build_ionic_multipole_lattice(double box_len) {
    int n = fft3d::N;
    double h = box_len / (double)n;
    double[3][8] centers = {
        { 1.5, 1.5, 1.5 }, { 4.5, 1.5, 1.5 },
        { 1.5, 4.5, 1.5 }, { 4.5, 4.5, 1.5 },
        { 1.5, 1.5, 4.5 }, { 4.5, 1.5, 4.5 },
        { 1.5, 4.5, 4.5 }, { 4.5, 4.5, 4.5 },
    };
    double[8] charges = { 1.0, -1.0, -1.0, 1.0, -1.0, 1.0, 1.0, -1.0 };
    double inv_2s2 = 1.0 / (2.0 * 0.42 * 0.42);

    for (int z = 0; z < n; z++) {
        double pz = ((double)z + 0.5) * h;
        for (int y = 0; y < n; y++) {
            double py = ((double)y + 0.5) * h;
            int off = (z * n + y) * n;
            for (int x = 0; x < n; x++) {
                double px = ((double)x + 0.5) * h;
                double val = 0.0;
                for (int c = 0; c < 8; c++) {
                    double dx = periodic_delta(px, centers[c][0], box_len);
                    double dy = periodic_delta(py, centers[c][1], box_len);
                    double dz = periodic_delta(pz, centers[c][2], box_len);
                    double r2 = dx * dx + dy * dy + dz * dz;
                    val += charges[c] * math_det::exp(-r2 * inv_2s2);
                }
                poisson::g_rho[off + x] = val;
            }
        }
    }
}

fn void build_plasma_turbulence_charge(double box_len) {
    int n = fft3d::N;
    ulong state = 0x504F4953534F4E33;
    double sum = 0.0;
    int total = n * n * n;
    for (int i = 0; i < total; i++) {
        state = state * 6364136223846793005 + 1442695040888963407;
        double u = ((double)(state >> 40) / 16777216.0) - 0.5;
        int x = i & (n - 1);
        int y = (i >> 5) & (n - 1);
        int z = (i >> 10) & (n - 1);
        double env = math_det::sin(math_det::TWO_PI * (double)x / (double)n)
                   * math_det::cos(math_det::TWO_PI * (double)y / (double)n)
                   + 0.4 * math_det::sin(4.0 * math_det::TWO_PI * (double)z / (double)n);
        double v = 2.0 * env + 0.35 * u;
        poisson::g_rho[i] = v;
        sum += v;
    }
    double mean = sum / (double)total;
    for (int i = 0; i < total; i++) {
        poisson::g_rho[i] -= mean;
    }
    (void)box_len;
}

fn ulong benchmark() @export("benchmark") {
    fft3d::init_twiddles();
    double box_len = math_det::TWO_PI;
    ulong h = math_det::fnv1a_init();

    // Case 1: Trigonometric eigenmode with 4th-order Mehrstellen Green's function
    build_trig_eigenmode_charge(box_len);
    poisson::solve_periodic(box_len, poisson::GreenKernel.MEHRSTELLEN_4TH);
    PoissonMetrics m1 = diagnostics::evaluate_solution(box_len);
    if (m1.mehrstellen_residual_l2 > 1e-10) {
        return 0xDEAD0001;
    }
    h = math_det::fnv1a_mix_f64(h, m1.electrostatic_energy);
    h = math_det::fnv1a_mix_f64(h, m1.field_energy);
    h = math_det::fnv1a_mix_f64(h, m1.mehrstellen_residual_l2);
    h = math_det::fnv1a_mix_f64(h, m1.max_abs_phi);

    // Case 2: 3D ionic octupole lattice solved with all 3 Green kernels
    build_ionic_multipole_lattice(box_len);
    poisson::GreenKernel[3] kernels = {
        poisson::GreenKernel.SEVEN_POINT,
        poisson::GreenKernel.MEHRSTELLEN_4TH,
        poisson::GreenKernel.SPECTRAL_EXACT,
    };
    for (int k = 0; k < 3; k++) {
        poisson::solve_periodic(box_len, kernels[k]);
        PoissonMetrics mk = diagnostics::evaluate_solution(box_len);
        if (k == 1 && mk.mehrstellen_residual_l2 > 1e-10) {
            return 0xDEAD0002;
        }
        h = math_det::fnv1a_mix_f64(h, mk.electrostatic_energy);
        h = math_det::fnv1a_mix_f64(h, mk.field_energy);
        h = math_det::fnv1a_mix_f64(h, mk.max_abs_phi);
        h = math_det::fnv1a_mix_f64(h, mk.dipole_moment_z);
        h = math_det::fnv1a_mix_f64(h, mk.spectral_shell_low);
        h = math_det::fnv1a_mix_f64(h, mk.spectral_shell_high);
    }

    // Case 3: Multi-harmonic plasma charge density with Mehrstellen Green's function
    build_plasma_turbulence_charge(box_len);
    poisson::solve_periodic(box_len, poisson::GreenKernel.MEHRSTELLEN_4TH);
    PoissonMetrics m3 = diagnostics::evaluate_solution(box_len);
    if (m3.mehrstellen_residual_l2 > 1e-10) {
        return 0xDEAD0003;
    }
    h = math_det::fnv1a_mix_f64(h, m3.electrostatic_energy);
    h = math_det::fnv1a_mix_f64(h, m3.field_energy);
    h = math_det::fnv1a_mix_f64(h, m3.spectral_shell_low);
    h = math_det::fnv1a_mix_f64(h, m3.spectral_shell_high);

    return h;
}
