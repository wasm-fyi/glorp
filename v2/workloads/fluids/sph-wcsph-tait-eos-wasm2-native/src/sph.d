module sph;

import kernel;
import spatial_hash;

extern (C) @nogc nothrow:

struct SphSystem {
    int count;
    int fluid_count;
    double h;
    double dp;          // initial particle spacing
    double mass;        // particle mass
    double rho0;        // rest density
    double c0;          // numerical speed of sound
    double tait_b;      // B = rho0 * c0^2 / 7
    double dom_w;
    double dom_h;

    double[MAX_PARTICLES] x;
    double[MAX_PARTICLES] y;
    double[MAX_PARTICLES] vx;
    double[MAX_PARTICLES] vy;
    double[MAX_PARTICLES] ax;
    double[MAX_PARTICLES] ay;
    double[MAX_PARTICLES] rho;
    double[MAX_PARTICLES] rho_tmp;
    double[MAX_PARTICLES] p;
    double[MAX_PARTICLES] xsph_vx;
    double[MAX_PARTICLES] xsph_vy;
    ubyte[MAX_PARTICLES] is_wall;

    CubicSplineLut lut;
    SpatialHash hash;
}

private void add_particle(SphSystem* sys, double px, double py, double vx0, double vy0, ubyte wall) {
    if (sys.count >= MAX_PARTICLES) return;
    int i = sys.count++;
    sys.x[i] = px;
    sys.y[i] = py;
    sys.vx[i] = vx0;
    sys.vy[i] = vy0;
    sys.ax[i] = 0.0;
    sys.ay[i] = 0.0;
    sys.rho[i] = sys.rho0;
    sys.p[i] = 0.0;
    sys.is_wall[i] = wall;
}

void sph_init_dam_break(SphSystem* sys) {
    sys.count = 0;
    sys.dp = 0.032;
    sys.h = 1.35 * sys.dp;
    sys.rho0 = 1000.0;
    sys.mass = sys.rho0 * sys.dp * sys.dp;
    sys.c0 = 16.0;
    sys.tait_b = (sys.rho0 * sys.c0 * sys.c0) / 7.0;
    sys.dom_w = 1.28;
    sys.dom_h = 0.80;

    init_kernel_lut(&sys.lut, sys.h);

    // 1. Fluid dam column on the left (12 x 16 = 192 particles)
    for (int iy = 0; iy < 16; iy++) {
        for (int ix = 0; ix < 12; ix++) {
            double px = 2.0 * sys.dp + cast(double)ix * sys.dp;
            double py = 2.0 * sys.dp + cast(double)iy * sys.dp;
            add_particle(sys, px, py, 0.0, 0.0, 0);
        }
    }

    // 2. Shallow pool on the right + falling splash droplet
    for (int iy = 0; iy < 3; iy++) {
        for (int ix = 12; ix < 37; ix++) {
            double px = 2.0 * sys.dp + cast(double)ix * sys.dp;
            double py = 2.0 * sys.dp + cast(double)iy * sys.dp;
            add_particle(sys, px, py, 0.0, 0.0, 0);
        }
    }
    // Falling droplet centered at (0.85, 0.45)
    for (int dy = -2; dy <= 2; dy++) {
        for (int dx = -2; dx <= 2; dx++) {
            if (dx * dx + dy * dy <= 5) {
                double px = 0.85 + cast(double)dx * sys.dp;
                double py = 0.45 + cast(double)dy * sys.dp;
                add_particle(sys, px, py, -0.35, -1.6, 0);
            }
        }
    }

    sys.fluid_count = sys.count;

    // 3. Static boundary wall particles (double layer along floor and side walls)
    int nx_wall = cast(int)(sys.dom_w / sys.dp) + 1;
    int ny_wall = cast(int)(sys.dom_h / sys.dp) + 1;
    for (int ix = 0; ix < nx_wall; ix++) {
        double px = cast(double)ix * sys.dp;
        add_particle(sys, px, sys.dp, 0.0, 0.0, 1);
        add_particle(sys, px, 0.0, 0.0, 0.0, 1);
    }
    for (int iy = 2; iy < ny_wall; iy++) {
        double py = cast(double)iy * sys.dp;
        add_particle(sys, sys.dp, py, 0.0, 0.0, 1);
        add_particle(sys, sys.dom_w - sys.dp, py, 0.0, 0.0, 1);
    }
}

private void compute_density_and_pressure(SphSystem* sys, bool shepard) {
    double two_h = 2.0 * sys.h;
    double r2_cut = two_h * two_h;

    for (int i = 0; i < sys.count; i++) {
        int gx, gy;
        hash_cell_coords(&sys.hash, sys.x[i], sys.y[i], &gx, &gy);

        double rho_sum = 0.0;
        double w_sum = 0.0;

        for (int cy = gy - 1; cy <= gy + 1; cy++) {
            if (cy < 0 || cy >= GRID_NY) continue;
            for (int cx = gx - 1; cx <= gx + 1; cx++) {
                if (cx < 0 || cx >= GRID_NX) continue;
                int j = sys.hash.head[cy * GRID_NX + cx];
                while (j != -1) {
                    double dx = sys.x[i] - sys.x[j];
                    double dy = sys.y[i] - sys.y[j];
                    double r2 = dx * dx + dy * dy;
                    if (r2 < r2_cut) {
                        double r = sqrt_d(r2);
                        double w, dw_r;
                        eval_kernel_lut(&sys.lut, r, &w, &dw_r);
                        rho_sum += sys.mass * w;
                        w_sum += (sys.mass / sys.rho0) * w;
                    }
                    j = sys.hash.next[j];
                }
            }
        }

        if (shepard && w_sum > 0.25) {
            rho_sum /= w_sum;
        }
        if (rho_sum < 0.7 * sys.rho0) rho_sum = 0.7 * sys.rho0;
        sys.rho[i] = rho_sum;

        // Monaghan Tait Equation of State (gamma = 7), tension clamped at free surface
        double ratio = rho_sum / sys.rho0;
        double r2 = ratio * ratio;
        double r7 = r2 * r2 * r2 * ratio;
        double press = sys.tait_b * (r7 - 1.0);
        if (press < 0.0) press = 0.0;
        sys.p[i] = press;
    }
}

private void compute_forces(SphSystem* sys) {
    double two_h = 2.0 * sys.h;
    double r2_cut = two_h * two_h;
    double eta2 = 0.01 * sys.h * sys.h;
    double alpha = 0.14; // Monaghan artificial viscosity coefficient
    double xsph_eps = 0.12;

    for (int i = 0; i < sys.fluid_count; i++) {
        int gx, gy;
        hash_cell_coords(&sys.hash, sys.x[i], sys.y[i], &gx, &gy);

        double fx = 0.0;
        double fy = -9.81;
        double dvx_xsph = 0.0;
        double dvy_xsph = 0.0;

        double p_rho2_i = sys.p[i] / (sys.rho[i] * sys.rho[i]);

        for (int cy = gy - 1; cy <= gy + 1; cy++) {
            if (cy < 0 || cy >= GRID_NY) continue;
            for (int cx = gx - 1; cx <= gx + 1; cx++) {
                if (cx < 0 || cx >= GRID_NX) continue;
                int j = sys.hash.head[cy * GRID_NX + cx];
                while (j != -1) {
                    if (j != i) {
                        double dx = sys.x[i] - sys.x[j];
                        double dy = sys.y[i] - sys.y[j];
                        double r2 = dx * dx + dy * dy;
                        if (r2 < r2_cut && r2 > 1e-14) {
                            double r = sqrt_d(r2);
                            double w, dw_r;
                            eval_kernel_lut(&sys.lut, r, &w, &dw_r);

                            double p_rho2_j = sys.p[j] / (sys.rho[j] * sys.rho[j]);
                            double grad_x = dw_r * dx;
                            double grad_y = dw_r * dy;

                            double dvx = sys.vx[i] - sys.vx[j];
                            double dvy = sys.vy[i] - sys.vy[j];
                            double v_dot_r = dvx * dx + dvy * dy;

                            double pi_ij = 0.0;
                            if (v_dot_r < 0.0) {
                                double mu = (sys.h * v_dot_r) / (r2 + eta2);
                                double rho_bar = 0.5 * (sys.rho[i] + sys.rho[j]);
                                pi_ij = (-alpha * sys.c0 * mu) / rho_bar;
                            }

                            double coeff = -sys.mass * (p_rho2_i + p_rho2_j + pi_ij);
                            fx += coeff * grad_x;
                            fy += coeff * grad_y;

                            if (sys.is_wall[j] == 0) {
                                double w_fac = (sys.mass / (0.5 * (sys.rho[i] + sys.rho[j]))) * w;
                                dvx_xsph -= xsph_eps * dvx * w_fac;
                                dvy_xsph -= xsph_eps * dvy * w_fac;
                            }
                        }
                    }
                    j = sys.hash.next[j];
                }
            }
        }

        sys.ax[i] = clamp_d(fx, -400.0, 400.0);
        sys.ay[i] = clamp_d(fy, -400.0, 400.0);
        sys.xsph_vx[i] = dvx_xsph;
        sys.xsph_vy[i] = dvy_xsph;
    }
}

void sph_step(SphSystem* sys, double dt, bool shepard) {
    hash_clear_and_build(&sys.hash, sys.count, &sys.x[0], &sys.y[0], -sys.dp, -sys.dp, 2.0 * sys.h);
    compute_density_and_pressure(sys, shepard);
    compute_forces(sys);

    double min_x = 1.6 * sys.dp;
    double max_x = sys.dom_w - 1.6 * sys.dp;
    double min_y = 1.6 * sys.dp;
    double max_y = sys.dom_h - 1.6 * sys.dp;

    for (int i = 0; i < sys.fluid_count; i++) {
        sys.vx[i] += dt * sys.ax[i];
        sys.vy[i] += dt * sys.ay[i];

        sys.x[i] += dt * (sys.vx[i] + sys.xsph_vx[i]);
        sys.y[i] += dt * (sys.vy[i] + sys.xsph_vy[i]);

        if (sys.x[i] < min_x) { sys.x[i] = min_x; sys.vx[i] = -0.3 * sys.vx[i]; }
        if (sys.x[i] > max_x) { sys.x[i] = max_x; sys.vx[i] = -0.3 * sys.vx[i]; }
        if (sys.y[i] < min_y) { sys.y[i] = min_y; sys.vy[i] = -0.3 * sys.vy[i]; }
        if (sys.y[i] > max_y) { sys.y[i] = max_y; sys.vy[i] = -0.3 * sys.vy[i]; }
    }
}
