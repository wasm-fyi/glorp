module lbm;

const int NX = 64;
const int NY = 64;
const int CELLS = NX * NY;
const int Q = 9;
const int STEPS = 240;

const double TAU = 0.58;
const double OMEGA = 1.0 / TAU;
const double U_LID = 0.10;

const int[9] CX = { 0, 1, 0, -1, 0, 1, -1, -1, 1 };
const int[9] CY = { 0, 0, 1, 0, -1, 1, 1, -1, -1 };
const int[9] OPP = { 0, 3, 4, 1, 2, 7, 8, 5, 6 };
const double[9] W = {
    4.0 / 9.0,
    1.0 / 9.0, 1.0 / 9.0, 1.0 / 9.0, 1.0 / 9.0,
    1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0, 1.0 / 36.0
};

// Cell masks: 0 = fluid, 1 = stationary wall, 2 = moving top lid
char[CELLS] g_mask;
double[CELLS * Q] g_f0;
double[CELLS * Q] g_f1;
double[CELLS] g_rho;
double[CELLS] g_ux;
double[CELLS] g_uy;

fn void init_cavity() {
    for (int y = 0; y < NY; y++) {
        for (int x = 0; x < NX; x++) {
            int idx = y * NX + x;
            char m = 0;
            if (y == NY - 1 && x > 0 && x < NX - 1) {
                m = 2; // moving top lid
            } else if (x == 0 || x == NX - 1 || y == 0 || y == NY - 1) {
                m = 1; // stationary solid wall
            }
            g_mask[idx] = m;
            g_rho[idx] = 1.0;
            g_ux[idx] = 0.0;
            g_uy[idx] = 0.0;

            int base = idx * Q;
            for (int k = 0; k < Q; k++) {
                g_f0[base + k] = W[k];
                g_f1[base + k] = W[k];
            }
        }
    }
}

fn void step_bgk(double* f_src, double* f_dst) {
    for (int y = 1; y < NY - 1; y++) {
        for (int x = 1; x < NX - 1; x++) {
            int idx = y * NX + x;
            if (g_mask[idx] != 0) continue;

            int base = idx * Q;
            double f_0 = f_src[base + 0];
            double f_1 = f_src[base + 1];
            double f_2 = f_src[base + 2];
            double f_3 = f_src[base + 3];
            double f_4 = f_src[base + 4];
            double f_5 = f_src[base + 5];
            double f_6 = f_src[base + 6];
            double f_7 = f_src[base + 7];
            double f_8 = f_src[base + 8];

            double rho = f_0 + f_1 + f_2 + f_3 + f_4 + f_5 + f_6 + f_7 + f_8;
            double inv_rho = 1.0 / rho;
            double ux = ((f_1 + f_5 + f_8) - (f_3 + f_6 + f_7)) * inv_rho;
            double uy = ((f_2 + f_5 + f_6) - (f_4 + f_7 + f_8)) * inv_rho;

            g_rho[idx] = rho;
            g_ux[idx] = ux;
            g_uy[idx] = uy;

            double u2 = 1.5 * (ux * ux + uy * uy);

            for (int k = 0; k < Q; k++) {
                double cu = 3.0 * ((double)CX[k] * ux + (double)CY[k] * uy);
                double feq = W[k] * rho * (1.0 + cu + 0.5 * cu * cu - u2);
                double f_post = f_src[base + k] + OMEGA * (feq - f_src[base + k]);

                int nx = x + CX[k];
                int ny = y + CY[k];
                int nidx = ny * NX + nx;
                char nm = g_mask[nidx];

                if (nm == 0) {
                    f_dst[nidx * Q + k] = f_post;
                } else if (nm == 1) {
                    f_dst[base + OPP[k]] = f_post;
                } else {
                    // Moving top lid half-way momentum bounce-back
                    double corr = 6.0 * W[k] * rho * ((double)CX[k] * U_LID);
                    f_dst[base + OPP[k]] = f_post - corr;
                }
            }
        }
    }
}

fn ulong run_cavity() {
    init_cavity();
    for (int s = 0; s < STEPS; s++) {
        if ((s & 1) == 0) {
            step_bgk(&g_f0[0], &g_f1[0]);
        } else {
            step_bgk(&g_f1[0], &g_f0[0]);
        }
    }

    // Recompute final macroscopic fields and check mass conservation
    double* f_final = ((STEPS & 1) == 0) ? &g_f0[0] : &g_f1[0];
    double total_mass = 0.0;
    ulong hash = 14695981039346656037UL;

    for (int y = 1; y < NY - 1; y++) {
        for (int x = 1; x < NX - 1; x++) {
            int idx = y * NX + x;
            int base = idx * Q;
            double rho = 0.0;
            double mx = 0.0;
            double my = 0.0;
            for (int k = 0; k < Q; k++) {
                double fk = f_final[base + k];
                rho += fk;
                mx += (double)CX[k] * fk;
                my += (double)CY[k] * fk;
            }
            double ux = mx / rho;
            double uy = my / rho;
            total_mass += rho;

            ulong brho = *(ulong*)&rho;
            ulong bux = *(ulong*)&ux;
            ulong buy = *(ulong*)&uy;
            hash ^= brho;
            hash *= 1099511628211UL;
            hash ^= bux;
            hash *= 1099511628211UL;
            hash ^= buy;
            hash *= 1099511628211UL;
        }
    }

    double expected_mass = (double)((NX - 2) * (NY - 2));
    double diff = total_mass - expected_mass;
    if (diff < -1.0 || diff > 1.0) return 0;

    return hash;
}
