#include "prismatic.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

static void hash_double(XXH64_state_t *h, double val, double scale) {
    double s = val * scale;
    if (s > 9.0e15) s = 9.0e15;
    if (s < -9.0e15) s = -9.0e15;
    int64_t q = (int64_t)(s >= 0.0 ? s + 0.5 : s - 0.5);
    XXH64_update(h, &q, sizeof(q));
}

static int verify_jacobian_and_incline(void) {
    RigidBody bodies[2];
    rb_init_static(&bodies[0], v3(0.0, 0.0, 0.0), quat_id());
    rb_init_box(&bodies[1], 2.5, 0.2, 0.2, 0.2, v3(0.0, 0.0, 0.0), quat_id());

    /* 30-degree inclined slider axis */
    Vec3 axis = v3_normed(v3(0.8660254037844386, -0.5, 0.0));
    PrismaticJoint j;
    prismatic_init(&j, 0, &bodies[0], 1, &bodies[1], v3(0.0, 0.0, 0.0), axis, -0.8, 0.8, 2500.0, 40.0);

    /* 1. Verify pure sliding velocity lies exactly in the nullspace of the 5-row Jacobian */
    bodies[1].vel = v3_scale(axis, 3.25);
    PrismaticJacobian jac;
    prismatic_build_jacobian(&j, bodies, &jac);
    for (int r = 0; r < 5; ++r) {
        double jv = v3_dot(jac.j_va[r], bodies[0].vel) + v3_dot(jac.j_wa[r], bodies[0].ang_vel) +
                    v3_dot(jac.j_vb[r], bodies[1].vel) + v3_dot(jac.j_wb[r], bodies[1].ang_vel);
        if (fabs(jv) > 1e-13) return 0;
    }

    /* 2. Free frictionless slide from rest down 30-degree ramp under gravity g=10 */
    bodies[1].vel = v3(0.0, 0.0, 0.0);
    double dt = 1.0 / 240.0;
    Vec3 grav = v3(0.0, -10.0, 0.0);
    for (int s = 0; s < 48; ++s) { /* 0.2s -> displacement = 0.5 * (10 * sin(30deg)) * 0.2^2 = 0.1 m */
        prismatic_step_system(bodies, 2, &j, 1, dt, grav, 8);
    }
    double expected_slide = 0.5 * 5.0 * (48.0 * dt) * (48.0 * dt);
    if (fabs(j.last_slide - expected_slide) > 0.008) return 0;
    if (j.last_err_perp > 1e-4 || j.last_err_rot > 1e-4) return 0;

    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_jacobian_and_incline()) {
        return 0xDEAD000300000001ULL;
    }

    XXH64_state_t *hasher = XXH64_createState();
    XXH64_reset(hasher, 0x517CC1B727220A95ULL);

    const double dt = 1.0 / 240.0;
    const Vec3 gravity = v3(0.0, -9.80665, 0.0);

    /* System 1: Hydraulic elevator cabin + dynamic counterweight with motor & spring end-stops */
    RigidBody elev_bodies[3];
    rb_init_static(&elev_bodies[0], v3(0.0, 0.0, 0.0), quat_id());
    rb_init_box(&elev_bodies[1], 45.0, 0.6, 0.8, 0.6, v3(0.0, 0.0, 0.0), quat_id());
    rb_init_box(&elev_bodies[2], 12.0, 0.25, 0.3, 0.25, v3(0.0, 0.4, 0.0), quat_id());

    PrismaticJoint elev_joints[2];
    prismatic_init(&elev_joints[0], 0, &elev_bodies[0], 1, &elev_bodies[1],
                   v3(0.0, 0.0, 0.0), v3(0.0, 1.0, 0.0), -0.35, 1.80, 18000.0, 320.0);
    elev_joints[0].motor_max_force = 950.0;

    prismatic_init(&elev_joints[1], 1, &elev_bodies[1], 2, &elev_bodies[2],
                   v3(0.0, 0.4, 0.0), v3(1.0, 0.0, 0.0), -0.45, 0.45, 4200.0, 95.0);
    elev_joints[1].motor_max_force = 180.0;

    for (int step = 0; step < 360; ++step) {
        double t = step * dt;
        elev_joints[0].motor_target_vel = (step < 180) ? 1.85 : -2.10;
        elev_joints[1].motor_target_vel = 1.4 * sin(6.0 * t);

        /* Off-center lateral impulse test on elevator cabin to exercise 5-row torque lock */
        if (step == 60 || step == 200) {
            elev_bodies[1].torque = v3(0.0, 0.0, 420.0);
            elev_bodies[1].force = v3(160.0, 0.0, 0.0);
        }

        prismatic_step_system(elev_bodies, 3, elev_joints, 2, dt, gravity, 10);

        if ((step % 4) == 0) {
            for (int ji = 0; ji < 2; ++ji) {
                hash_double(hasher, elev_joints[ji].last_slide, 1.0e5);
                hash_double(hasher, elev_joints[ji].last_slide_vel, 1.0e5);
                hash_double(hasher, elev_joints[ji].lambda_motor, 1.0e5);
                for (int r = 0; r < 5; ++r) {
                    hash_double(hasher, elev_joints[ji].lambda_5[r], 1.0e5);
                }
            }
        }
    }

    /* System 2: Tilted 2-body pneumatic shock-absorber piston dropping onto spring stop */
    RigidBody piston_bodies[2];
    Quat q_tilt = quat_from_axis_angle(v3(0.0, 1.0, 1.0), 0.42);
    rb_init_box(&piston_bodies[0], 18.0, 0.5, 0.3, 0.3, v3(0.0, 2.0, 0.0), q_tilt);
    rb_init_box(&piston_bodies[1], 6.5, 0.3, 0.25, 0.25, v3(0.0, 2.0, 0.0), q_tilt);

    Vec3 piston_axis = quat_rotate(q_tilt, v3(0.0, 1.0, 0.0));
    PrismaticJoint pjoint;
    prismatic_init(&pjoint, 0, &piston_bodies[0], 1, &piston_bodies[1],
                   v3(0.0, 2.0, 0.0), piston_axis, -0.55, 0.55, 9500.0, 140.0);
    pjoint.motor_max_force = 35.0; /* light pneumatic friction */
    pjoint.motor_target_vel = 0.0;

    for (int step = 0; step < 300; ++step) {
        if ((step % 75) == 10) {
            piston_bodies[1].force = v3_scale(piston_axis, -1800.0);
            piston_bodies[0].torque = v3(45.0, -30.0, 25.0);
        }
        prismatic_step_system(piston_bodies, 2, &pjoint, 1, dt, gravity, 10);

        if (pjoint.last_err_perp > 5e-3 || pjoint.last_err_rot > 5e-3) {
            return 0xDEAD000300000002ULL;
        }
        if ((step % 4) == 0) {
            hash_double(hasher, pjoint.last_slide, 1.0e5);
            hash_double(hasher, pjoint.last_slide_vel, 1.0e5);
            hash_double(hasher, piston_bodies[0].pos.y, 1.0e5);
            hash_double(hasher, piston_bodies[1].quat.w, 1.0e6);
        }
    }

    uint64_t digest = XXH64_digest(hasher);
    XXH64_freeState(hasher);
    return digest;
}
