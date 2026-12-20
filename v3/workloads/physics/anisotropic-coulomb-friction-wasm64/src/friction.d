module friction;

import core.simd;
import math_wasm;
import cone_proj;

@nogc nothrow:

enum size_t MAX_BODIES = 32;
enum size_t MAX_CONTACTS = 64;

enum ConeModel : int {
    EllipticNewton = 0,
    Pyramid8 = 1,
}

struct RigidBody {
    float4 pos;       /* [x, y, z, 0] */
    float4 vel;       /* [vx, vy, vz, 0] */
    float4 omega;     /* [wx, wy, wz, 0] */
    float4 ext_force; /* [fx, fy, fz, 0] */
    float4 ext_torque;/* [tx, ty, tz, 0] */
    float inv_mass;
    float inv_inertia;
}

struct AnisoContactRow {
    size_t body_idx;
    float4 r;          /* lever arm from COM to contact point */
    float4 n;          /* outward ground normal */
    float4 t1;         /* primary anisotropy tangent (e.g. blade / tire longitudinal) */
    float4 t2;         /* secondary anisotropy tangent (lateral) */
    double mu1_s;      /* static friction along t1 */
    double mu1_k;      /* kinetic friction along t1 */
    double mu2_s;      /* static friction along t2 */
    double mu2_k;      /* kinetic friction along t2 */
    double c_visc1;    /* viscous drag coefficient along t1 */
    double c_visc2;    /* viscous drag coefficient along t2 */
    double penetration;/* >= 0 penetration depth for Baumgarte bias */
    double lambda_n;   /* normal impulse >= 0 */
    double lambda_t1;  /* tangent 1 friction impulse */
    double lambda_t2;  /* tangent 2 friction impulse */
    double eff_n;      /* 1 / (J_n M^-1 J_n^T) */
    double eff_t1;     /* 1 / (J_t1 M^-1 J_t1^T) */
    double eff_t2;     /* 1 / (J_t2 M^-1 J_t2^T) */
    double bias_n;
}

struct SimStats {
    double total_ke;
    double max_cone_violation;
    double complementarity_err;
    double total_normal_impulse;
    double total_t1_impulse;
    double total_t2_impulse;
}

struct FrictionWorld {
    @nogc nothrow:
    RigidBody[MAX_BODIES] bodies;
    AnisoContactRow[MAX_CONTACTS] contacts;
    size_t num_bodies;
    size_t num_contacts;
    double dt;

    void reset(size_t nb, size_t nc, double time_step) {
        num_bodies = nb;
        num_contacts = nc;
        dt = time_step;
        foreach (i; 0 .. MAX_BODIES) {
            bodies[i].pos = splat4(0.0f);
            bodies[i].vel = splat4(0.0f);
            bodies[i].omega = splat4(0.0f);
            bodies[i].ext_force = splat4(0.0f);
            bodies[i].ext_torque = splat4(0.0f);
            bodies[i].inv_mass = 0.0f;
            bodies[i].inv_inertia = 0.0f;
        }
        foreach (i; 0 .. MAX_CONTACTS) {
            contacts[i] = AnisoContactRow.init;
        }
    }

    /// Computes effective mass 1 / (inv_m + inv_I * ||r x d||^2) using SIMD128 cross/dot.
    double computeEffMass(ref const RigidBody b, float4 r, float4 dir) {
        float4 rxd = cross3Simd(r, dir);
        float ang_term = b.inv_inertia * dot3Simd(rxd, rxd);
        double denom = cast(double)(b.inv_mass + ang_term);
        return (denom > 1e-12) ? (1.0 / denom) : 0.0;
    }

    /// Applies an impulse vector along `dir` at contact point `r` onto body `b`.
    void applyImpulse(ref RigidBody b, float4 r, float4 dir, double j_mag) {
        float4 imp = dir * splat4(cast(float)j_mag);
        b.vel += imp * splat4(b.inv_mass);
        float4 tau = cross3Simd(r, imp);
        b.omega += tau * splat4(b.inv_inertia);
    }

    /// Contact point velocity v_c = v + omega x r (SIMD128).
    float4 contactVelocity(ref const RigidBody b, float4 r) {
        return b.vel + cross3Simd(b.omega, r);
    }

    /// Advances one timestep with semi-implicit Euler + dual-tangent PGS anisotropic friction solver.
    SimStats step(ConeModel model, int pg_iters) {
        float fdt = cast(float)dt;
        float4 vdt = splat4(fdt);

        // 1. Integrate unconstrained velocities from external forces/torques (gravity + propulsion + steering)
        foreach (i; 0 .. num_bodies) {
            bodies[i].vel += bodies[i].ext_force * splat4(bodies[i].inv_mass) * vdt;
            bodies[i].omega += bodies[i].ext_torque * splat4(bodies[i].inv_inertia) * vdt;
        }

        // 2. Setup effective masses & warm-start impulses
        foreach (c; 0 .. num_contacts) {
            auto row = &contacts[c];
            auto b = &bodies[row.body_idx];
            row.eff_n = computeEffMass(*b, row.r, row.n);
            row.eff_t1 = computeEffMass(*b, row.r, row.t1);
            row.eff_t2 = computeEffMass(*b, row.r, row.t2);

            double baumgarte = (row.penetration > 0.0005) ? (0.18 / dt) * (row.penetration - 0.0005) : 0.0;
            row.bias_n = -baumgarte;

            // Warm start with clamped previous impulses
            row.lambda_n *= 0.85;
            row.lambda_t1 *= 0.85;
            row.lambda_t2 *= 0.85;
            applyImpulse(*b, row.r, row.n, row.lambda_n);
            applyImpulse(*b, row.r, row.t1, row.lambda_t1);
            applyImpulse(*b, row.r, row.t2, row.lambda_t2);
        }

        // 3. Projected Gauss-Seidel (PGS) iterations with coupled normal + anisotropic cone projection
        foreach (_iter; 0 .. pg_iters) {
            foreach (c; 0 .. num_contacts) {
                auto row = &contacts[c];
                auto b = &bodies[row.body_idx];

                // 3a. Normal Signorini constraint: lambda_n >= 0
                float4 vc = contactVelocity(*b, row.r);
                double vn = cast(double)dot3Simd(vc, row.n);
                double old_n = row.lambda_n;
                double d_n = -row.eff_n * (vn + row.bias_n);
                double new_n = old_n + d_n;
                if (new_n < 0.0) new_n = 0.0;
                double delta_n = new_n - old_n;
                row.lambda_n = new_n;
                applyImpulse(*b, row.r, row.n, delta_n);

                // 3b. Dual-tangent anisotropic Coulomb dry + viscous friction update
                vc = contactVelocity(*b, row.r);
                double vt1 = cast(double)dot3Simd(vc, row.t1);
                double vt2 = cast(double)dot3Simd(vc, row.t2);

                // Viscous damping coupling inside effective compliance:
                //   f_dry + c_visc * v_t_new  =>  target dv = -(vt + damp_term)
                double eff_1 = row.eff_t1 / (1.0 + row.c_visc1 * row.eff_t1 * dt);
                double eff_2 = row.eff_t2 / (1.0 + row.c_visc2 * row.eff_t2 * dt);

                double cand_t1 = row.lambda_t1 - eff_1 * vt1;
                double cand_t2 = row.lambda_t2 - eff_2 * vt2;

                // Stribeck dry friction bounds along orthogonal blade/tire axes
                double mu1 = stribeckMu(row.mu1_s, row.mu1_k, vt1, 0.35);
                double mu2 = stribeckMu(row.mu2_s, row.mu2_k, vt2, 0.35);
                double bound_a = mu1 * row.lambda_n;
                double bound_b = mu2 * row.lambda_n;

                TangentPair proj = (model == ConeModel.EllipticNewton)
                    ? projectEllipticCone(cand_t1, cand_t2, bound_a, bound_b)
                    : projectPyramid8Cone(cand_t1, cand_t2, bound_a, bound_b);

                // Apply viscous impulse contribution separately (linearly damped, not capped by dry cone)
                double visc1 = -row.c_visc1 * dt * vt1 * (eff_1 / (row.eff_t1 > 1e-12 ? row.eff_t1 : 1.0));
                double visc2 = -row.c_visc2 * dt * vt2 * (eff_2 / (row.eff_t2 > 1e-12 ? row.eff_t2 : 1.0));
                double target_t1 = proj.f1 + visc1;
                double target_t2 = proj.f2 + visc2;

                double dt1 = target_t1 - row.lambda_t1;
                double dt2 = target_t2 - row.lambda_t2;
                row.lambda_t1 = target_t1;
                row.lambda_t2 = target_t2;

                applyImpulse(*b, row.r, row.t1, dt1);
                applyImpulse(*b, row.r, row.t2, dt2);
            }
        }

        // 4. Integrate positions & collect complementarity + cone feasibility stats
        SimStats stats;
        stats.total_ke = 0.0;
        stats.max_cone_violation = 0.0;
        stats.complementarity_err = 0.0;
        stats.total_normal_impulse = 0.0;
        stats.total_t1_impulse = 0.0;
        stats.total_t2_impulse = 0.0;

        foreach (i; 0 .. num_bodies) {
            bodies[i].pos += bodies[i].vel * vdt;
            double m = 1.0 / cast(double)bodies[i].inv_mass;
            double inertia = 1.0 / cast(double)bodies[i].inv_inertia;
            double v2 = cast(double)dot3Simd(bodies[i].vel, bodies[i].vel);
            double w2 = cast(double)dot3Simd(bodies[i].omega, bodies[i].omega);
            stats.total_ke += 0.5 * m * v2 + 0.5 * inertia * w2;
        }

        foreach (c; 0 .. num_contacts) {
            auto row = &contacts[c];
            auto b = &bodies[row.body_idx];
            float4 vc = contactVelocity(*b, row.r);
            double vn = cast(double)dot3Simd(vc, row.n);
            if (vn > 0.0) {
                stats.complementarity_err += row.lambda_n * vn;
            }
            stats.total_normal_impulse += row.lambda_n;
            stats.total_t1_impulse += fabsD(row.lambda_t1);
            stats.total_t2_impulse += fabsD(row.lambda_t2);
        }

        return stats;
    }
}
