module solver;

import types;

/// Executes one Ordinary State-Based Peridynamics (OSB-PD) explicit time step:
/// 1. Half-step velocity + full-step position integration with Mode-I grip loading
/// 2. Bond extension, stretch fracture check, nonlocal dilatation theta, damage phi
/// 3. Scalar force state t_ij (spherical bulk + deviatoric shear + bond damping)
/// 4. Dual force density assembly: f_i = sum_j (t_ij + t_ji) * dir_ij * eff_vol_j
/// 5. Second half-step velocity update
void stepOSBPeridynamics(
    ref NodeState ns,
    ref BondGraph bg,
    const ref MaterialParams mat,
    uint step_idx,
    ref uint broken_total,
    ref double fracture_energy
) @nogc nothrow {
    const double dt = mat.dt;
    const double half_dt = 0.5 * dt;
    const double inv_rho = 1.0 / mat.density;
    const double ramp = step_idx < 14 ? (cast(double)(step_idx + 1) / 14.0) : 1.0;
    const double v_grip = mat.grip_vel * ramp;
    const double h_y = cast(double)(NY - 1) * mat.dx;

    // 1. Leapfrog / Velocity-Verlet first half-kick & drift
    for (uint i = 0; i < NUM_NODES; i++) {
        const ubyte bc = ns.bc_type[i];
        if (bc == BC_TOP_GRIP) {
            ns.vx[i] = 0.0;
            ns.vy[i] = v_grip;
            ns.vz[i] = 0.0;
            ns.y[i] += dt * v_grip;
        } else if (bc == BC_BOT_GRIP) {
            ns.vx[i] = 0.0;
            ns.vy[i] = -v_grip;
            ns.vz[i] = 0.0;
            ns.y[i] -= dt * v_grip;
        } else {
            double vx = ns.vx[i] + half_dt * ns.ax[i];
            double vy = ns.vy[i] + half_dt * ns.ay[i];
            double vz = ns.vz[i] + half_dt * ns.az[i];

            // Early notch-opening dynamic stress wave impulse to initiate rapid crack run
            if (bc == BC_NOTCH_PULSE && step_idx < 8) {
                const double sign_y = ns.y0[i] >= 0.5 * h_y ? 1.0 : -1.0;
                vy += sign_y * 0.22 * mat.grip_vel;
            }

            ns.vx[i] = vx;
            ns.vy[i] = vy;
            ns.vz[i] = vz;
            ns.x[i] += dt * vx;
            ns.y[i] += dt * vy;
            ns.z[i] += dt * vz;
        }
    }

    // 2. Bond extension state e_ij, irreversible critical-stretch breakage,
    //    nonlocal dilatation theta_i, and damage scalar phi_i
    const double s0 = mat.crit_s0;
    const double three_k = 3.0 * mat.bulk_k;
    const double fifteen_mu = 15.0 * mat.shear_mu;

    for (uint i = 0; i < NUM_NODES; i++) {
        const uint b0 = bg.row_ptr[i];
        const uint b1 = bg.row_ptr[i + 1];
        const double xi = ns.x[i];
        const double yi = ns.y[i];
        const double zi = ns.z[i];
        const double m_i = ns.m_weight[i];
        const double inv_m = 1.0 / m_i;

        double theta_acc = 0.0;
        double intact_vol = 0.0;

        for (uint b = b0; b < b1; b++) {
            if (bg.intact[b] == 0) {
                bg.ext_e[b] = 0.0;
                bg.scalar_t[b] = 0.0;
                continue;
            }

            const uint j = bg.nbr_idx[b];
            const double dx = ns.x[j] - xi;
            const double dy = ns.y[j] - yi;
            const double dz = ns.z[j] - zi;
            const double def_len = fastSqrt(dx * dx + dy * dy + dz * dz);
            const double ref_len = bg.xi_len[b];
            const double ext = def_len - ref_len;
            const double stretch = ext / ref_len;

            // Critical stretch fracture criterion (irreversible history variable)
            // Keep boundary grip rows intact to prevent premature grip pull-out
            if (stretch > s0 && ns.bc_type[i] == BC_FREE && ns.bc_type[j] == BC_FREE) {
                bg.intact[b] = 0;
                bg.intact[bg.dual_idx[b]] = 0;
                bg.ext_e[b] = 0.0;
                bg.scalar_t[b] = 0.0;
                broken_total++;
                fracture_energy += 0.5 * mat.bulk_k * stretch * stretch * bg.eff_vol[b] * ns.vol[i];
                continue;
            }

            bg.ext_e[b] = ext;
            const double ev = bg.eff_vol[b];
            theta_acc += bg.omega[b] * ref_len * ext * ev;
            intact_vol += ev;
        }

        const double theta_i = 3.0 * inv_m * theta_acc;
        ns.theta[i] = theta_i;
        ns.damage[i] = 1.0 - (intact_vol / ns.init_vol_sum[i]);

        // 3. Compute Ordinary State-Based scalar force state t_ij
        const double sph_coeff = (three_k * theta_i) * inv_m;
        const double dev_coeff = fifteen_mu * inv_m;
        const double third_theta = (1.0 / 3.0) * theta_i;

        for (uint b = b0; b < b1; b++) {
            if (bg.intact[b] == 0) {
                bg.scalar_t[b] = 0.0;
                continue;
            }
            const double ref_len = bg.xi_len[b];
            const double w = bg.omega[b];
            const double ext = bg.ext_e[b];
            const double ext_dev = ext - third_theta * ref_len;
            bg.scalar_t[b] = (sph_coeff * ref_len + dev_coeff * ext_dev) * w;
        }
    }

    // 4. Dual force density assembly: f_i = sum_j (t_ij - t_ji) * dir_ij * eff_vol_j
    //    plus relative-velocity bond damping for high-frequency dispersion control
    const double damp = mat.damping;
    for (uint i = 0; i < NUM_NODES; i++) {
        if (ns.bc_type[i] == BC_TOP_GRIP || ns.bc_type[i] == BC_BOT_GRIP) {
            ns.fx[i] = 0.0;
            ns.fy[i] = 0.0;
            ns.fz[i] = 0.0;
            ns.ax[i] = 0.0;
            ns.ay[i] = 0.0;
            ns.az[i] = 0.0;
            continue;
        }

        const uint b0 = bg.row_ptr[i];
        const uint b1 = bg.row_ptr[i + 1];
        const double xi = ns.x[i];
        const double yi = ns.y[i];
        const double zi = ns.z[i];
        const double vxi = ns.vx[i];
        const double vyi = ns.vy[i];
        const double vzi = ns.vz[i];

        double fx = 0.0;
        double fy = 0.0;
        double fz = 0.0;

        for (uint b = b0; b < b1; b++) {
            if (bg.intact[b] == 0) continue;

            const uint j = bg.nbr_idx[b];
            const uint dual = bg.dual_idx[b];
            const double dx = ns.x[j] - xi;
            const double dy = ns.y[j] - yi;
            const double dz = ns.z[j] - zi;
            const double len2 = dx * dx + dy * dy + dz * dz;
            if (len2 < 1.0e-24) continue;
            const double inv_len = 1.0 / fastSqrt(len2);
            const double nx_d = dx * inv_len;
            const double ny_d = dy * inv_len;
            const double nz_d = dz * inv_len;

            // Relative velocity projected along deformed bond axis
            const double dv_n = (ns.vx[j] - vxi) * nx_d + (ns.vy[j] - vyi) * ny_d + (ns.vz[j] - vzi) * nz_d;
            const double t_pair = (bg.scalar_t[b] + bg.scalar_t[dual]) + damp * (dv_n / bg.xi_len[b]);
            const double mag = t_pair * bg.eff_vol[b];

            fx += mag * nx_d;
            fy += mag * ny_d;
            fz += mag * nz_d;
        }

        ns.fx[i] = fx;
        ns.fy[i] = fy;
        ns.fz[i] = fz;

        const double ax = fx * inv_rho;
        const double ay = fy * inv_rho;
        const double az = fz * inv_rho;
        ns.ax[i] = ax;
        ns.ay[i] = ay;
        ns.az[i] = az;

        // 5. Second half-kick velocity update
        ns.vx[i] += half_dt * ax;
        ns.vy[i] += half_dt * ay;
        ns.vz[i] += half_dt * az;
    }
}

/// Analyzes the fractured material point field via BFS connected components on damaged nodes
/// (damage >= 0.20) to quantify crack tip advancement and spontaneous branch bifurcation span.
FractureDiagnostics analyzeFractureTopology(
    const ref NodeState ns,
    const ref BondGraph bg,
    const ref MaterialParams mat,
    uint broken_bonds,
    double fracture_energy,
    ref ubyte[NUM_NODES] visited,
    ref uint[NUM_NODES] bfs_queue
) @nogc nothrow {
    FractureDiagnostics diag;
    diag.broken_bonds = broken_bonds;
    diag.fracture_energy = fracture_energy;

    double ke = 0.0;
    double se = 0.0;
    double max_x = 0.0;
    double min_y = 1.0e9;
    double max_y = -1.0e9;
    uint dmg_cnt = 0;

    for (uint i = 0; i < NUM_NODES; i++) {
        visited[i] = 0;
        const double m = mat.density * ns.vol[i];
        ke += 0.5 * m * (ns.vx[i] * ns.vx[i] + ns.vy[i] * ns.vy[i] + ns.vz[i] * ns.vz[i]);
        se += 0.5 * mat.bulk_k * ns.theta[i] * ns.theta[i] * ns.vol[i];

        if (ns.damage[i] >= 0.18) {
            dmg_cnt++;
            if (ns.x0[i] > max_x) max_x = ns.x0[i];
            if (ns.y0[i] < min_y) min_y = ns.y0[i];
            if (ns.y0[i] > max_y) max_y = ns.y0[i];
        }
    }

    uint comps = 0;
    for (uint i = 0; i < NUM_NODES; i++) {
        if (ns.damage[i] < 0.18 || visited[i] != 0) continue;
        comps++;
        uint q_head = 0;
        uint q_tail = 0;
        bfs_queue[q_tail++] = i;
        visited[i] = 1;

        while (q_head < q_tail) {
            const uint u = bfs_queue[q_head++];
            const uint b0 = bg.row_ptr[u];
            const uint b1 = bg.row_ptr[u + 1];
            for (uint b = b0; b < b1; b++) {
                const uint v = bg.nbr_idx[b];
                if (visited[v] == 0 && ns.damage[v] >= 0.18) {
                    visited[v] = 1;
                    bfs_queue[q_tail++] = v;
                }
            }
        }
    }

    diag.damaged_nodes = dmg_cnt;
    diag.crack_components = comps;
    diag.max_crack_x = max_x;
    diag.branch_span_y = dmg_cnt > 0 ? (max_y - min_y) : 0.0;
    diag.kinetic_energy = ke;
    diag.strain_energy = se;
    return diag;
}
