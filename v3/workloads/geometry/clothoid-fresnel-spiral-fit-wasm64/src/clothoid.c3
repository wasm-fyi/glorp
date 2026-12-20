module clothoid;

import cmath;
import fresnel;

struct Pose2D {
    double x;
    double y;
    double theta;
}

struct ClothoidSeg {
    double x0;
    double y0;
    double theta0;
    double k0;
    double dk;
    double length;
    int iters;
    bool converged;
}

// Bertolazzi-Frego initial guess for the curvature-variation parameter A.
fn double initial_guess_a(double phi0, double phi1) {
    double x = phi0 + phi1;
    // Cubic polynomial fit from Bertolazzi & Frego (2015) Section 3
    double x2 = x * x;
    return x * (2.40 + 0.08 * x2);
}

// Solves the G1 Hermite interpolation problem between poses p0 and p1 using
// Bertolazzi-Frego damped Newton root-finding on Y0(2A, delta - A, phi0) = 0.
fn ClothoidSeg solve_g1(Pose2D p0, Pose2D p1) {
    ClothoidSeg seg;
    seg.x0 = p0.x;
    seg.y0 = p0.y;
    seg.theta0 = p0.theta;
    seg.k0 = 0.0;
    seg.dk = 0.0;
    seg.length = 0.0;
    seg.iters = 0;
    seg.converged = false;

    double dx = p1.x - p0.x;
    double dy = p1.y - p0.y;
    double r = cmath::sqrt(dx * dx + dy * dy);
    if (r < 1e-12) {
        return seg;
    }

    double phi = cmath::atan2(dy, dx);
    double phi0 = cmath::norm_angle(p0.theta - phi);
    double phi1 = cmath::norm_angle(p1.theta - phi);
    double delta = phi1 - phi0;

    // Seed Newton iteration from Bertolazzi-Frego guess
    double a = initial_guess_a(phi0, phi1);
    double[3] xv;
    double[3] yv;

    for (int iter = 0; iter < 32; iter++) {
        seg.iters = iter + 1;
        fresnel::generalized_fresnel_cs(3, 2.0 * a, delta - a, phi0, &xv[0], &yv[0]);
        double g = yv[0];
        if (cmath::fabs(g) < 1e-12) {
            seg.converged = true;
            break;
        }
        double gp = xv[2] - xv[1];
        if (cmath::fabs(gp) < 1e-12) {
            break;
        }
        double step = -g / gp;
        step = cmath::clamp(step, -1.5, 1.5);

        // Simple backtracking line search for global robustness
        double best_a = a + step;
        double abs_g = cmath::fabs(g);
        for (int ls = 0; ls < 6; ls++) {
            double cand = a + step;
            double[1] xc;
            double[1] yc;
            fresnel::generalized_fresnel_cs(1, 2.0 * cand, delta - cand, phi0, &xc[0], &yc[0]);
            if (cmath::fabs(yc[0]) < abs_g) {
                best_a = cand;
                break;
            }
            step *= 0.5;
        }
        a = best_a;
    }

    fresnel::generalized_fresnel_cs(1, 2.0 * a, delta - a, phi0, &xv[0], &yv[0]);
    if (cmath::fabs(yv[0]) < 1e-8) {
        seg.converged = true;
    }
    if (cmath::fabs(xv[0]) < 1e-12) {
        seg.converged = false;
        return seg;
    }

    double len = r / xv[0];
    if (len <= 0.0) {
        seg.converged = false;
        return seg;
    }

    seg.length = len;
    seg.k0 = (delta - a) / len;
    seg.dk = (2.0 * a) / (len * len);
    return seg;
}

fn Pose2D eval_pose(ClothoidSeg* seg, double s, double* out_kappa) {
    Pose2D p;
    double[1] xv;
    double[1] yv;
    fresnel::generalized_fresnel_cs(1, seg.dk * s * s, seg.k0 * s, seg.theta0, &xv[0], &yv[0]);
    p.x = seg.x0 + s * xv[0];
    p.y = seg.y0 + s * yv[0];
    p.theta = cmath::norm_angle(seg.theta0 + (seg.k0 + 0.5 * seg.dk * s) * s);
    *out_kappa = seg.k0 + seg.dk * s;
    return p;
}

fn double bending_energy(ClothoidSeg* seg) {
    double k1 = seg.k0 + seg.dk * seg.length;
    return seg.length * (seg.k0 * seg.k0 + seg.k0 * k1 + k1 * k1) / 3.0;
}
