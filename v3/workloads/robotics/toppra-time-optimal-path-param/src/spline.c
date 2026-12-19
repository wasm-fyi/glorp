#include "toppra.h"

/* Evaluate Catmull-Rom cubic spline segment position, 1st & 2nd path derivatives */
static void catmull_rom_eval(double p0, double p1, double p2, double p3, double t,
                             double *q, double *qp, double *qpp)
{
    double t2 = t * t;
    double t3 = t2 * t;

    double c0 = -0.5 * t + t2 - 0.5 * t3;
    double c1 =  1.0 - 2.5 * t2 + 1.5 * t3;
    double c2 =  0.5 * t + 2.0 * t2 - 1.5 * t3;
    double c3 = -0.5 * t2 + 0.5 * t3;

    double d0 = -0.5 + 2.0 * t - 1.5 * t2;
    double d1 = -5.0 * t + 4.5 * t2;
    double d2 =  0.5 + 4.0 * t - 4.5 * t2;
    double d3 = -1.0 * t + 1.5 * t2;

    double dd0 = 2.0 - 3.0 * t;
    double dd1 = -5.0 + 9.0 * t;
    double dd2 = 4.0 - 9.0 * t;
    double dd3 = -1.0 + 3.0 * t;

    *q   = p0 * c0 + p1 * c1 + p2 * c2 + p3 * c3;
    *qp  = p0 * d0 + p1 * d1 + p2 * d2 + p3 * d3;
    *qpp = p0 * dd0 + p1 * dd1 + p2 * dd2 + p3 * dd3;
}

void toppra_build_path_and_dynamics(ToppraProblem *p, int path_id) {
    static const double wps0[7][TOPP_DOF] = {
        {-1.20, -0.60,  0.40, -0.50,  0.20, -0.80},
        {-0.55,  0.15,  1.05,  0.25, -0.45,  0.10},
        { 0.25,  0.75,  0.35,  0.80,  0.65,  0.75},
        { 0.90,  0.30, -0.45,  0.15,  1.10, -0.20},
        { 1.35, -0.45, -0.85, -0.65,  0.35, -0.95},
        { 0.85, -0.80, -0.15, -0.25, -0.55,  0.35},
        { 0.15, -0.20,  0.65,  0.45,  0.10,  1.05}
    };
    static const double wps1[7][TOPP_DOF] = {
        { 1.10,  0.40, -0.50,  0.60, -0.30,  0.90},
        { 0.45,  0.95,  0.20, -0.15,  0.55,  0.25},
        {-0.35,  0.45,  0.90, -0.75,  0.95, -0.60},
        {-1.05, -0.25,  0.55, -0.10,  0.20, -1.10},
        {-0.70, -0.90, -0.35,  0.65, -0.75, -0.25},
        { 0.15, -0.55, -0.85,  0.95, -0.20,  0.60},
        { 0.80,  0.10, -0.15,  0.30,  0.45,  1.15}
    };
    const double (*wps)[TOPP_DOF] = (path_id == 0) ? wps0 : wps1;

    const double tmax[TOPP_DOF] = {88.0, 96.0, 68.0, 42.0, 32.0, 24.0};
    const double qdmax[TOPP_DOF] = {2.4, 2.1, 2.6, 3.2, 3.5, 4.2};
    const double qddmax[TOPP_DOF] = {6.5, 6.0, 7.5, 9.5, 11.0, 14.0};
    for (int j = 0; j < TOPP_DOF; j++) {
        p->tau_max[j] = tmax[j];
        p->qd_max[j] = qdmax[j];
        p->qdd_max[j] = qddmax[j];
    }

    const int n_seg = 6;
    for (int i = 0; i <= TOPP_GRID; i++) {
        double s = (double)i / (double)TOPP_GRID;
        double u_global = s * (double)n_seg;
        int seg = (int)floor(u_global);
        if (seg >= n_seg) seg = n_seg - 1;
        double t = u_global - (double)seg;

        int i0 = (seg > 0) ? (seg - 1) : 0;
        int i1 = seg;
        int i2 = seg + 1;
        int i3 = (seg + 2 <= n_seg) ? (seg + 2) : n_seg;

        GridPoint *gp = &p->pts[i];
        double x_vmax = 1e9;

        for (int j = 0; j < TOPP_DOF; j++) {
            double q, qp, qpp;
            catmull_rom_eval(wps[i0][j], wps[i1][j], wps[i2][j], wps[i3][j], t, &q, &qp, &qpp);
            qp *= (double)n_seg;
            qpp *= (double)(n_seg * n_seg);
            gp->q[j] = q;
            gp->qd[j] = qp;
            gp->qdd[j] = qpp;

            double abs_qp = fabs(qp);
            if (abs_qp > 1e-6) {
                double xv = (p->qd_max[j] / abs_qp);
                xv *= xv;
                if (xv < x_vmax) x_vmax = xv;
            }
        }
        gp->x_vel_max = x_vmax;

        /* Coupled 6-DOF rigid-body manipulator inverse dynamics:
         * tau = M(q)*(qp*u + qpp*x) + C(q, qp)*x + g(q)
         *     = a_dyn * u + b_dyn * x + c_dyn */
        double q1 = gp->q[1], q2 = gp->q[2];
        double c1 = cos(q1), s1 = sin(q1), c12 = cos(q1 + q2), s12 = sin(q1 + q2);

        double M_diag[TOPP_DOF] = {
            4.2 + 1.4 * c1 * c1 + 0.6 * c12 * c12,
            4.8 + 1.2 * cos(q2),
            2.6 + 0.5 * cos(gp->q[3]),
            1.15,
            0.75,
            0.42
        };
        double M_c01 = 0.65 * sin(q2);
        double M_c12 = 0.85 + 0.45 * cos(q2);

        for (int j = 0; j < TOPP_DOF; j++) {
            double m_qp = M_diag[j] * gp->qd[j];
            double m_qpp = M_diag[j] * gp->qdd[j];
            if (j == 0) {
                m_qp += M_c01 * gp->qd[1];
                m_qpp += M_c01 * gp->qdd[1];
            } else if (j == 1) {
                m_qp += M_c01 * gp->qd[0] + M_c12 * gp->qd[2];
                m_qpp += M_c01 * gp->qdd[0] + M_c12 * gp->qdd[2];
            } else if (j == 2) {
                m_qp += M_c12 * gp->qd[1];
                m_qpp += M_c12 * gp->qdd[1];
            }

            /* Centripetal/Coriolis quadratic term in q' */
            double coriolis = 0.0;
            if (j == 0) coriolis = -0.55 * sin(2.0 * q1) * gp->qd[0] * gp->qd[1];
            else if (j == 1) coriolis = -0.45 * sin(q2) * (2.0 * gp->qd[1] * gp->qd[2] + gp->qd[2] * gp->qd[2]);
            else if (j == 2) coriolis = 0.45 * sin(q2) * gp->qd[1] * gp->qd[1];

            /* Gravity torque */
            double grav = 0.0;
            if (j == 1) grav = 24.5 * c1 + 11.2 * c12;
            else if (j == 2) grav = 11.2 * c12 + 2.5 * s1;
            else if (j == 3) grav = 3.8 * cos(q1 + q2 + gp->q[3]);
            else if (j == 4) grav = 1.4 * s12;

            gp->a_dyn[j] = m_qp;
            gp->b_dyn[j] = m_qpp + coriolis;
            gp->c_dyn[j] = grav;
        }
    }
}
