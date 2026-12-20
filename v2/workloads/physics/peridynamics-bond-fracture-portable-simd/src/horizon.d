module horizon;

import types;

/// Checks whether a bond segment (x1, y1) -> (x2, y2) intersects the horizontal
/// pre-existing edge crack located at y = y_crack, x in [0, x_notch].
pragma(inline, true)
private bool crossesPreNotch(
    double x1, double y1,
    double x2, double y2,
    double x_notch, double y_crack
) @nogc nothrow pure {
    const double dy1 = y1 - y_crack;
    const double dy2 = y2 - y_crack;
    if ((dy1 > 0.0 && dy2 > 0.0) || (dy1 < 0.0 && dy2 < 0.0)) {
        return false;
    }
    const double denom = y2 - y1;
    if (fastAbs(denom) < 1.0e-15) {
        return false;
    }
    const double t = (y_crack - y1) / denom;
    if (t < 0.0 || t > 1.0) {
        return false;
    }
    const double x_hit = x1 + t * (x2 - x1);
    return x_hit <= x_notch;
}

/// Initializes a 3D brittle glass/concrete plate specimen with pre-notch and loading strips.
void initSpecimen(ref NodeState ns, const ref MaterialParams mat) @nogc nothrow {
    const double dx = mat.dx;
    const double cell_vol = dx * dx * dx;
    const double h_y = cast(double)(NY - 1) * dx;
    const double l_x = cast(double)(NX - 1) * dx;

    uint idx = 0;
    for (uint iz = 0; iz < NZ; iz++) {
        const double zp = cast(double)iz * dx;
        for (uint iy = 0; iy < NY; iy++) {
            const double yp = cast(double)iy * dx;
            for (uint ix = 0; ix < NX; ix++) {
                const double xp = cast(double)ix * dx;
                ns.x0[idx] = xp;
                ns.y0[idx] = yp;
                ns.z0[idx] = zp;

                ns.x[idx] = xp;
                ns.y[idx] = yp;
                ns.z[idx] = zp;

                ns.vx[idx] = 0.0;
                ns.vy[idx] = 0.0;
                ns.vz[idx] = 0.0;
                ns.ax[idx] = 0.0;
                ns.ay[idx] = 0.0;
                ns.az[idx] = 0.0;
                ns.fx[idx] = 0.0;
                ns.fy[idx] = 0.0;
                ns.fz[idx] = 0.0;

                ns.vol[idx] = cell_vol;
                ns.m_weight[idx] = 0.0;
                ns.init_vol_sum[idx] = 0.0;
                ns.theta[idx] = 0.0;
                ns.damage[idx] = 0.0;

                // Boundary grips along top & bottom 2 rows, plus initial notch-tip stress wave
                if (iy >= NY - 2) {
                    ns.bc_type[idx] = BC_TOP_GRIP;
                } else if (iy <= 1) {
                    ns.bc_type[idx] = BC_BOT_GRIP;
                } else if (xp <= 0.24 * l_x && fastAbs(yp - 0.5 * h_y) <= 2.2 * dx) {
                    ns.bc_type[idx] = BC_NOTCH_PULSE;
                } else {
                    ns.bc_type[idx] = BC_FREE;
                }
                idx++;
            }
        }
    }
}

/// Builds the spatial hash grid and constructs the nonlocal horizon CSR bond graph
/// with partial-volume boundary correction, pre-notch severing, and dual-bond links.
void buildHorizonGraph(
    ref NodeState ns,
    ref BondGraph bg,
    ref SpatialHash sh,
    const ref MaterialParams mat
) @nogc nothrow {
    const double inv_h = 1.0 / mat.horizon;
    const double delta = mat.horizon;
    const double delta2 = delta * delta;
    const double half_dx = 0.5 * mat.dx;

    // Pre-existing horizontal edge notch from left edge to 22% of plate width
    const double x_notch = 0.22 * cast(double)(NX - 1) * mat.dx;
    const double y_crack = 0.5 * cast(double)(NY - 1) * mat.dx;

    for (uint c = 0; c < NUM_CELLS; c++) {
        sh.cell_head[c] = -1;
    }

    // Insert all material points into spatial hash cells
    for (uint i = 0; i < NUM_NODES; i++) {
        int cx = cast(int)(ns.x0[i] * inv_h);
        int cy = cast(int)(ns.y0[i] * inv_h);
        int cz = cast(int)(ns.z0[i] * inv_h);
        if (cx < 0) cx = 0;
        if (cx >= cast(int)GRID_CX) cx = cast(int)GRID_CX - 1;
        if (cy < 0) cy = 0;
        if (cy >= cast(int)GRID_CY) cy = cast(int)GRID_CY - 1;
        if (cz < 0) cz = 0;
        if (cz >= cast(int)GRID_CZ) cz = cast(int)GRID_CZ - 1;

        const uint cell = (cast(uint)cz * GRID_CY + cast(uint)cy) * GRID_CX + cast(uint)cx;
        sh.node_next[i] = sh.cell_head[cell];
        sh.cell_head[cell] = cast(int)i;
    }

    // Build CSR horizon lists via 3x3x3 cell neighborhood search
    uint bond_cursor = 0;
    for (uint i = 0; i < NUM_NODES; i++) {
        bg.row_ptr[i] = bond_cursor;

        const double xi = ns.x0[i];
        const double yi = ns.y0[i];
        const double zi = ns.z0[i];

        int cx0 = cast(int)(xi * inv_h);
        int cy0 = cast(int)(yi * inv_h);
        int cz0 = cast(int)(zi * inv_h);
        if (cx0 < 0) cx0 = 0;
        if (cx0 >= cast(int)GRID_CX) cx0 = cast(int)GRID_CX - 1;
        if (cy0 < 0) cy0 = 0;
        if (cy0 >= cast(int)GRID_CY) cy0 = cast(int)GRID_CY - 1;
        if (cz0 < 0) cz0 = 0;
        if (cz0 >= cast(int)GRID_CZ) cz0 = cast(int)GRID_CZ - 1;

        double m_acc = 0.0;
        double v_acc = 0.0;

        for (int dz = -1; dz <= 1; dz++) {
            const int cz = cz0 + dz;
            if (cz < 0 || cz >= cast(int)GRID_CZ) continue;
            for (int dy = -1; dy <= 1; dy++) {
                const int cy = cy0 + dy;
                if (cy < 0 || cy >= cast(int)GRID_CY) continue;
                for (int dx = -1; dx <= 1; dx++) {
                    const int cx = cx0 + dx;
                    if (cx < 0 || cx >= cast(int)GRID_CX) continue;

                    const uint cell = (cast(uint)cz * GRID_CY + cast(uint)cy) * GRID_CX + cast(uint)cx;
                    int j_signed = sh.cell_head[cell];
                    while (j_signed >= 0) {
                        const uint j = cast(uint)j_signed;
                        j_signed = sh.node_next[j];
                        if (j == i) continue;

                        const double rx = ns.x0[j] - xi;
                        const double ry = ns.y0[j] - yi;
                        const double rz = ns.z0[j] - zi;
                        const double dist2 = rx * rx + ry * ry + rz * rz;
                        if (dist2 > delta2) continue;

                        // Sever initial bonds that cross the pre-existing crack notch
                        if (crossesPreNotch(xi, yi, ns.x0[j], ns.y0[j], x_notch, y_crack)) {
                            continue;
                        }

                        if (bond_cursor >= MAX_BONDS) break;

                        const double dist = fastSqrt(dist2);
                        // Partial-volume correction beta near horizon boundary
                        double beta = 1.0;
                        if (dist > delta - half_dx) {
                            beta = (delta + half_dx - dist) / mat.dx;
                            if (beta < 0.15) beta = 0.15;
                            if (beta > 1.0) beta = 1.0;
                        }

                        const double w = delta / dist;
                        const double ev = beta * ns.vol[j];

                        bg.nbr_idx[bond_cursor] = j;
                        bg.dual_idx[bond_cursor] = bond_cursor;
                        bg.xi_len[bond_cursor] = dist;
                        bg.omega[bond_cursor] = w;
                        bg.eff_vol[bond_cursor] = ev;
                        bg.ext_e[bond_cursor] = 0.0;
                        bg.scalar_t[bond_cursor] = 0.0;
                        bg.intact[bond_cursor] = 1;

                        m_acc += w * dist2 * ev;
                        v_acc += ev;
                        bond_cursor++;
                    }
                }
            }
        }

        ns.m_weight[i] = m_acc > 1.0e-20 ? m_acc : 1.0e-20;
        ns.init_vol_sum[i] = v_acc > 1.0e-20 ? v_acc : 1.0e-20;
    }
    bg.row_ptr[NUM_NODES] = bond_cursor;
    bg.num_bonds = bond_cursor;

    // Resolve reverse-bond dual_idx so (i -> j) links directly to (j -> i)
    for (uint i = 0; i < NUM_NODES; i++) {
        const uint b0 = bg.row_ptr[i];
        const uint b1 = bg.row_ptr[i + 1];
        for (uint b = b0; b < b1; b++) {
            const uint j = bg.nbr_idx[b];
            const uint jb0 = bg.row_ptr[j];
            const uint jb1 = bg.row_ptr[j + 1];
            for (uint jb = jb0; jb < jb1; jb++) {
                if (bg.nbr_idx[jb] == i) {
                    bg.dual_idx[b] = jb;
                    break;
                }
            }
        }
    }
}
