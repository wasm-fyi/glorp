module main;

import vecmath;
import hinge;

extern(C) @nogc nothrow:

enum uint MAX_BODIES = 8;
enum uint MAX_JOINTS = 6;

private __gshared RigidBody[MAX_BODIES] g_bodies;
private __gshared HingeJoint[MAX_JOINTS] g_joints;

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    h ^= h >> 33;
    return h;
}

private ulong q_val(double v, double scale) {
    double s = v * scale;
    long q = cast(long)(s >= 0.0 ? (s + 0.5) : (s - 0.5));
    return cast(ulong)q;
}

private void init_box_body(RigidBody* b, Vec3 pos, double mass, double hx, double hy, double hz) {
    b.pos = pos;
    b.vel = Vec3(0.0, 0.0, 0.0);
    b.rot = Quat(0.0, 0.0, 0.0, 1.0);
    b.omega = Vec3(0.0, 0.0, 0.0);
    if (mass <= 0.0) {
        b.invMass = 0.0;
        b.invInertiaBody = Vec3(0.0, 0.0, 0.0);
    } else {
        b.invMass = 1.0 / mass;
        double ixx = (mass / 12.0) * (4.0 * hy * hy + 4.0 * hz * hz);
        double iyy = (mass / 12.0) * (4.0 * hx * hx + 4.0 * hz * hz);
        double izz = (mass / 12.0) * (4.0 * hx * hx + 4.0 * hy * hy);
        b.invInertiaBody = Vec3(1.0 / ixx, 1.0 / iyy, 1.0 / izz);
    }
    body_update_inertia(b);
}

private void step_world(uint nBodies, uint nJoints, double dt, double gravityY, uint iters) {
    for (uint i = 0; i < nBodies; i++) {
        if (g_bodies[i].invMass > 0.0) {
            g_bodies[i].vel.y += gravityY * dt;
        }
        body_update_inertia(&g_bodies[i]);
    }
    for (uint j = 0; j < nJoints; j++) {
        hinge_prepare(&g_joints[j], g_bodies.ptr, dt);
    }
    for (uint it = 0; it < iters; it++) {
        for (uint j = 0; j < nJoints; j++) {
            hinge_solve_velocity(&g_joints[j], g_bodies.ptr, dt);
        }
    }
    for (uint i = 0; i < nBodies; i++) {
        if (g_bodies[i].invMass > 0.0) {
            g_bodies[i].pos = v_add(g_bodies[i].pos, v_scale(g_bodies[i].vel, dt));
            g_bodies[i].rot = q_integrate(g_bodies[i].rot, g_bodies[i].omega, dt);
        }
    }
}

private ulong verify_hinge_physics() {
    // 1. Door hitting hard upper angle limit (pi/3): must stop at stop without penetrating > 0.005 rad
    init_box_body(&g_bodies[0], Vec3(0.0, 0.0, 0.0), 0.0, 0.1, 1.0, 0.1);
    init_box_body(&g_bodies[1], Vec3(0.5, 0.0, 0.0), 8.0, 0.5, 0.9, 0.05);
    g_bodies[1].omega = Vec3(0.0, 6.0, 0.0);
    g_bodies[1].vel = Vec3(0.0, 0.0, -3.0);

    HingeJoint* hj = &g_joints[0];
    *hj = HingeJoint.init;
    hj.bodyA = 0;
    hj.bodyB = 1;
    hj.anchorA = Vec3(0.0, 0.0, 0.0);
    hj.anchorB = Vec3(-0.5, 0.0, 0.0);
    hj.axisA = Vec3(0.0, 1.0, 0.0);
    hj.axisB = Vec3(0.0, 1.0, 0.0);
    build_ortho_tangent(hj.axisA, &hj.refA, &hj.perpA);
    hj.refB = hj.refA;
    hj.enableLimits = true;
    hj.minAngle = -0.2;
    hj.maxAngle = PI / 3.0;
    hj.restitution = 0.0;

    double dt = 1.0 / 240.0;
    for (int s = 0; s < 120; s++) {
        step_world(2, 1, dt, 0.0, 16);
    }
    if (hj.angle > (PI / 3.0) + 0.005) return 0xDEAD000600000010UL;
    if (hj.posErrMag > 5e-4) return 0xDEAD000600000011UL;

    // 2. Torque-clamped flywheel motor spinning up from rest to targetOmega = 12 rad/s
    init_box_body(&g_bodies[0], Vec3(0.0, 0.0, 0.0), 0.0, 0.2, 0.2, 0.2);
    init_box_body(&g_bodies[1], Vec3(0.0, 0.0, 0.0), 3.0, 0.5, 0.5, 0.1);
    double Iz = 1.0 / g_bodies[1].invInertiaBody.z; // 3/12 * (1 + 1) = 0.5
    *hj = HingeJoint.init;
    hj.bodyA = 0;
    hj.bodyB = 1;
    hj.anchorA = Vec3(0.0, 0.0, 0.0);
    hj.anchorB = Vec3(0.0, 0.0, 0.0);
    hj.axisA = Vec3(0.0, 0.0, 1.0);
    hj.axisB = Vec3(0.0, 0.0, 1.0);
    build_ortho_tangent(hj.axisA, &hj.refA, &hj.perpA);
    hj.refB = hj.refA;
    hj.enableMotor = true;
    hj.servoMode = false;
    hj.targetOmega = 12.0;
    hj.maxTorque = 2.0;

    // After t = 1.0 s (240 steps), torque-limited angular velocity = (maxTorque / Iz) * 1.0 = 4.0 rad/s
    for (int s = 0; s < 240; s++) {
        step_world(2, 1, dt, 0.0, 12);
    }
    double expW1 = (hj.maxTorque / Iz) * 1.0;
    if (m_fabs(g_bodies[1].omega.z - expW1) > 1e-4) return 0xDEAD000600000020UL;

    // After another 3.0 s, reaches and clamps cleanly at targetOmega = 12.0 rad/s
    for (int s = 0; s < 720; s++) {
        step_world(2, 1, dt, 0.0, 12);
    }
    if (m_fabs(g_bodies[1].omega.z - 12.0) > 1e-4) return 0xDEAD000600000021UL;

    return 0;
}

ulong benchmark() {
    ulong err = verify_hinge_physics();
    if (err != 0) return err;

    ulong checksum = 0xcbf29ce484222325UL;

    // Simulate a 3-link articulated robotic arm with joint limits and PD angular servos under gravity
    init_box_body(&g_bodies[0], Vec3(0.0, 2.0, 0.0), 0.0, 0.15, 0.15, 0.15);
    init_box_body(&g_bodies[1], Vec3(0.5, 2.0, 0.0), 3.5, 0.50, 0.08, 0.08);
    init_box_body(&g_bodies[2], Vec3(1.5, 2.0, 0.0), 2.5, 0.50, 0.07, 0.07);
    init_box_body(&g_bodies[3], Vec3(2.3, 2.0, 0.0), 1.5, 0.30, 0.06, 0.06);

    for (uint k = 0; k < 3; k++) {
        HingeJoint* j = &g_joints[k];
        *j = HingeJoint.init;
        j.bodyA = k;
        j.bodyB = k + 1;
        j.axisA = Vec3(0.0, 0.0, 1.0);
        j.axisB = Vec3(0.0, 0.0, 1.0);
        build_ortho_tangent(j.axisA, &j.refA, &j.perpA);
        j.refB = j.refA;
        j.enableLimits = true;
        j.enableMotor = true;
        j.servoMode = true;
        j.servoKp = 16.0;
    }

    g_joints[0].anchorA = Vec3(0.0, 0.0, 0.0);
    g_joints[0].anchorB = Vec3(-0.5, 0.0, 0.0);
    g_joints[0].minAngle = -1.2; g_joints[0].maxAngle = 1.4;
    g_joints[0].targetOmega = 5.0; g_joints[0].maxTorque = 45.0;

    g_joints[1].anchorA = Vec3(0.5, 0.0, 0.0);
    g_joints[1].anchorB = Vec3(-0.5, 0.0, 0.0);
    g_joints[1].minAngle = -2.0; g_joints[1].maxAngle = 2.0;
    g_joints[1].targetOmega = 7.0; g_joints[1].maxTorque = 28.0;

    g_joints[2].anchorA = Vec3(0.5, 0.0, 0.0);
    g_joints[2].anchorB = Vec3(-0.3, 0.0, 0.0);
    g_joints[2].minAngle = -1.6; g_joints[2].maxAngle = 1.6;
    g_joints[2].targetOmega = 9.0; g_joints[2].maxTorque = 14.0;

    double dt = 1.0 / 240.0;
    for (uint step = 0; step < 600; step++) {
        double t = cast(double)step * dt;
        g_joints[0].targetAngle = 0.8 * m_sin(1.8 * t);
        g_joints[1].targetAngle = -1.1 * m_cos(2.4 * t);
        g_joints[2].targetAngle = 0.9 * m_sin(3.2 * t + 0.5);

        step_world(4, 3, dt, -9.81, 18);

        if ((step % 15) == 0) {
            for (uint k = 0; k < 3; k++) {
                checksum = mix64(checksum, q_val(g_joints[k].angle, 1e6));
                checksum = mix64(checksum, q_val(g_joints[k].lambdaMotor, 1e6));
                checksum = mix64(checksum, q_val(g_joints[k].lambdaLimit, 1e6));
                checksum = mix64(checksum, q_val(g_joints[k].posErrMag, 1e7));
            }
            checksum = mix64(checksum, q_val(g_bodies[3].pos.x, 1e6));
            checksum = mix64(checksum, q_val(g_bodies[3].pos.y, 1e6));
        }
    }

    return checksum;
}
