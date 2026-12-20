module arm_model;

import math;

const int DOF = 6;

const int AXIS_Z = 0;
const int AXIS_Y = 1;
const int AXIS_X = 2;

struct LinkParams {
    double mass;
    math::Vec3 com;        // Center of mass in link local frame
    math::Vec3 offset;     // Joint origin offset in parent frame
    math::Mat3 inertia;    // Inertia tensor about link COM in link frame
    math::Mat3 base_rot;   // Fixed mount rotation from parent to joint frame
    int joint_axis;        // 0=Z, 1=Y, 2=X
    double damping;
    double torque_limit;
}

struct RobotArm {
    LinkParams[DOF] links;
}

fn void init_6dof_arm(RobotArm* arm) {
    // Link 0: Base Yaw (Z-axis)
    arm.links[0] = {
        .mass = 4.2,
        .com = { 0.0, 0.0, 0.06 },
        .offset = { 0.0, 0.0, 0.14 },
        .inertia = { { 0.045, 0.0, 0.0, 0.0, 0.045, 0.0, 0.0, 0.0, 0.032 } },
        .base_rot = { { 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0 } },
        .joint_axis = AXIS_Z,
        .damping = 0.25,
        .torque_limit = 160.0,
    };

    // Link 1: Shoulder Pitch (Y-axis)
    arm.links[1] = {
        .mass = 7.8,
        .com = { 0.21, 0.0, 0.02 },
        .offset = { 0.0, 0.12, 0.09 },
        .inertia = { { 0.028, 0.0, 0.0, 0.0, 0.195, 0.0, 0.0, 0.0, 0.188 } },
        .base_rot = { { 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0 } },
        .joint_axis = AXIS_Y,
        .damping = 0.30,
        .torque_limit = 160.0,
    };

    // Link 2: Elbow Pitch (Y-axis)
    arm.links[2] = {
        .mass = 4.6,
        .com = { 0.18, 0.0, 0.0 },
        .offset = { 0.425, -0.09, 0.0 },
        .inertia = { { 0.015, 0.0, 0.0, 0.0, 0.096, 0.0, 0.0, 0.0, 0.092 } },
        .base_rot = { { 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0 } },
        .joint_axis = AXIS_Y,
        .damping = 0.20,
        .torque_limit = 120.0,
    };

    // Link 3: Forearm Roll (X-axis)
    arm.links[3] = {
        .mass = 2.1,
        .com = { 0.08, 0.0, 0.01 },
        .offset = { 0.39, 0.0, 0.0 },
        .inertia = { { 0.008, 0.0, 0.0, 0.0, 0.016, 0.0, 0.0, 0.0, 0.016 } },
        .base_rot = { { 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0 } },
        .joint_axis = AXIS_X,
        .damping = 0.12,
        .torque_limit = 55.0,
    };

    // Link 4: Wrist Pitch (Y-axis)
    arm.links[4] = {
        .mass = 1.4,
        .com = { 0.04, 0.0, 0.0 },
        .offset = { 0.11, 0.0, 0.0 },
        .inertia = { { 0.004, 0.0, 0.0, 0.0, 0.006, 0.0, 0.0, 0.0, 0.006 } },
        .base_rot = { { 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0 } },
        .joint_axis = AXIS_Y,
        .damping = 0.08,
        .torque_limit = 40.0,
    };

    // Link 5: Tool Flange Yaw + Payload (Z-axis)
    arm.links[5] = {
        .mass = 1.25,
        .com = { 0.02, 0.0, 0.05 },
        .offset = { 0.085, 0.0, 0.0 },
        .inertia = { { 0.0045, 0.0, 0.0, 0.0, 0.0045, 0.0, 0.0, 0.0, 0.0032 } },
        .base_rot = { { 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0 } },
        .joint_axis = AXIS_Z,
        .damping = 0.05,
        .torque_limit = 35.0,
    };
}

fn math::Vec3 joint_axis_vec(int axis) @inline {
    if (axis == AXIS_Z) { return { 0.0, 0.0, 1.0 }; }
    else if (axis == AXIS_Y) { return { 0.0, 1.0, 0.0 }; }
    else { return { 1.0, 0.0, 0.0 }; }
}

fn math::Mat3 joint_rot_matrix(LinkParams* link, double q) @inline {
    math::Mat3 jq;
    if (link.joint_axis == AXIS_Z) { jq = math::m3_rot_z(q); }
    else if (link.joint_axis == AXIS_Y) { jq = math::m3_rot_y(q); }
    else { jq = math::m3_rot_x(q); }
    return math::m3_mul(link.base_rot, jq);
}
