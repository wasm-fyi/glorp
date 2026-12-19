#include "spice.h"
#include <math.h>

static inline double node_v(const double *x, int node) {
    return (node > 0) ? x[node - 1] : 0.0;
}

/*
 * Classic SPICE3 pnjlim: limits forward-bias junction voltage excursion per
 * Newton-Raphson step to avoid exponential overflow.
 */
double spice_pnjlim(double vnew, double vold, double vt, double vcrit, int *icheck) {
    if ((vnew > vcrit) && (fabs(vnew - vold) > 2.0 * vt)) {
        if (vold > 0.0) {
            double arg = 1.0 + (vnew - vold) / vt;
            if (arg > 0.0) {
                vnew = vold + vt * log(arg);
            } else {
                vnew = vcrit;
            }
        } else {
            vnew = vt * log(vnew / vt);
        }
        *icheck = 1;
    } else {
        *icheck = 0;
    }
    return vnew;
}

/*
 * Classic SPICE3 fetlim: damps MOSFET gate-source voltage steps across threshold
 * and deep-saturation boundaries.
 */
double spice_fetlim(double vnew, double vold, double vto) {
    double vtsthi = fabs(2.0 * (vold - vto)) + 2.0;
    double vtstlo = 0.5 * vtsthi + 2.0;
    double vtox = vto + 3.5;
    double delv = vnew - vold;

    if (vold >= vto) {
        if (vold >= vtox) {
            if (delv <= 0.0) {
                if (vnew >= vtox) {
                    if (-delv > vtstlo) {
                        vnew = vold - vtstlo;
                    }
                } else {
                    if (vnew < vto + 2.0) vnew = vto + 2.0;
                }
            } else {
                if (delv > vtsthi) {
                    vnew = vold + vtsthi;
                }
            }
        } else {
            if (delv <= 0.0) {
                if (vnew < vto - 0.5) vnew = vto - 0.5;
            } else {
                if (vnew > vto + 4.0) vnew = vto + 4.0;
            }
        }
    } else {
        if (delv <= 0.0) {
            if (-delv > vtsthi) {
                vnew = vold - vtsthi;
            }
        } else {
            double vtemp = vto + 0.5;
            if (vnew > vtemp) {
                vnew = vtemp;
            }
        }
    }
    return vnew;
}

void stamp_circuit_linearized(
    const Circuit *ckt,
    const double *x_cur,
    double *prev_vd,
    double *prev_vgs,
    double *prev_vds,
    double gmin,
    int limit_steps,
    CsrMna *mna,
    uint32_t *region_mask_out,
    double *kcl_only_rhs_out
) {
    csr_init(mna, ckt->dim);
    if (kcl_only_rhs_out) {
        for (int i = 0; i < ckt->dim; i++) kcl_only_rhs_out[i] = 0.0;
    }

    /* Minimum diagonal conductance from every non-ground node to ground */
    for (int n = 1; n <= ckt->num_nodes; n++) {
        csr_add_entry(mna, n - 1, n - 1, gmin);
    }

    uint32_t rmask = 0;
    const double vt_base = 0.02585199; /* kT/q at 300 K */

    for (int d = 0; d < ckt->num_devs; d++) {
        const Device *dev = &ckt->devs[d];
        switch (dev->type) {
            case DEV_RES: {
                double g = 1.0 / dev->p0;
                csr_stamp_conductance(mna, dev->n0, dev->n1, g);
                break;
            }
            case DEV_VSRC: {
                int bvar = ckt->num_nodes + dev->branch_idx;
                csr_stamp_vsrc(mna, dev->n0, dev->n1, bvar, dev->p0);
                break;
            }
            case DEV_ISRC: {
                /* Current flows from n0 to n1 */
                if (dev->n0 > 0) csr_add_rhs(mna, dev->n0 - 1, -dev->p0);
                if (dev->n1 > 0) csr_add_rhs(mna, dev->n1 - 1, dev->p0);
                break;
            }
            case DEV_DIODE: {
                double is = dev->p0;
                double n_id = dev->p1;
                double nvt = n_id * vt_base;
                double vcrit = nvt * log(nvt / (1.4142135623730951 * is));

                double vd = node_v(x_cur, dev->n0) - node_v(x_cur, dev->n1);
                if (limit_steps) {
                    int icheck = 0;
                    vd = spice_pnjlim(vd, prev_vd[d], nvt, vcrit, &icheck);
                }
                prev_vd[d] = vd;

                double id = 0.0;
                double gd = 0.0;
                if (vd >= -3.0 * nvt) {
                    double evd = exp(vd / nvt);
                    id = is * (evd - 1.0) + gmin * vd;
                    gd = (is / nvt) * evd + gmin;
                    rmask |= (1u << (d & 31));
                } else {
                    /* Linearized reverse-bias region to match SPICE3 */
                    double arg = (3.0 * nvt) / (vd * 2.718281828459045);
                    arg = arg * arg * arg;
                    id = -is * (1.0 + arg) + gmin * vd;
                    gd = (is * 3.0 * arg) / (-vd) + gmin;
                }
                double ieq = id - gd * vd;
                csr_stamp_conductance(mna, dev->n0, dev->n1, gd);
                if (dev->n0 > 0) csr_add_rhs(mna, dev->n0 - 1, -ieq);
                if (dev->n1 > 0) csr_add_rhs(mna, dev->n1 - 1, ieq);
                break;
            }
            case DEV_NMOS:
            case DEV_PMOS: {
                int is_pmos = (dev->type == DEV_PMOS);
                double pol = is_pmos ? -1.0 : 1.0;
                double kp = dev->p0;
                double vth = dev->p1; /* positive for NMOS, positive magnitude |Vtp| for PMOS */
                double lambda = dev->p2;

                double vd_raw = node_v(x_cur, dev->n0);
                double vg_raw = node_v(x_cur, dev->n1);
                double vs_raw = node_v(x_cur, dev->n2);

                double vds = pol * (vd_raw - vs_raw);
                double vgs = pol * (vg_raw - vs_raw);
                int reversed = 0;
                if (vds < 0.0) {
                    reversed = 1;
                    vds = -vds;
                    vgs = pol * (vg_raw - vd_raw);
                }

                if (limit_steps) {
                    vgs = spice_fetlim(vgs, prev_vgs[d], vth);
                    double vgd_new = vgs - vds;
                    double vgd_old = prev_vgs[d] - prev_vds[d];
                    double vgd_lim = spice_fetlim(vgd_new, vgd_old, vth);
                    vds = vgs - vgd_lim;
                    if (vds < 0.0) vds = 0.0;
                }
                prev_vgs[d] = vgs;
                prev_vds[d] = vds;

                double vov = vgs - vth;
                double ids = 0.0;
                double gm = 0.0;
                double gds = gmin;

                if (vov <= 0.0) {
                    /* Cutoff + weak subthreshold slope for smooth convergence */
                    double sub = 1e-9 * exp(vov / 0.06);
                    ids = sub * (1.0 - exp(-vds / 0.02585)) + gmin * vds;
                    gm = (sub / 0.06) * (1.0 - exp(-vds / 0.02585));
                    gds = sub * (exp(-vds / 0.02585) / 0.02585) + gmin;
                } else if (vds < vov) {
                    /* Linear / Triode region */
                    double mod = 1.0 + lambda * vds;
                    ids = kp * (vov * vds - 0.5 * vds * vds) * mod + gmin * vds;
                    gm = kp * vds * mod;
                    gds = kp * (vov - vds) * mod + kp * (vov * vds - 0.5 * vds * vds) * lambda + gmin;
                    rmask |= (1u << ((d * 2) & 31));
                } else {
                    /* Saturation region */
                    double mod = 1.0 + lambda * vds;
                    ids = 0.5 * kp * vov * vov * mod + gmin * vds;
                    gm = kp * vov * mod;
                    gds = 0.5 * kp * vov * vov * lambda + gmin;
                    rmask |= (1u << ((d * 2 + 1) & 31));
                }

                int eff_d = reversed ? dev->n2 : dev->n0;
                int eff_s = reversed ? dev->n0 : dev->n2;
                int eff_g = dev->n1;

                double ieq_signed = pol * (ids - gm * vgs - gds * vds);

                csr_stamp_conductance(mna, eff_d, eff_s, gds);
                csr_stamp_vccs(mna, eff_d, eff_s, eff_g, eff_s, gm);

                if (eff_d > 0) csr_add_rhs(mna, eff_d - 1, -ieq_signed);
                if (eff_s > 0) csr_add_rhs(mna, eff_s - 1, ieq_signed);
                break;
            }
        }
    }

    if (region_mask_out) {
        *region_mask_out = rmask;
    }
}
