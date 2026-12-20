module main;

import math_simd;
import costmap;
import dwa;

@nogc nothrow:

__gshared HallWorld g_world;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
ulong hashF32Quant(ulong h, float v, float scale) {
    float s = v * scale;
    if (s > 2147483000.0f) s = 2147483000.0f;
    if (s < -2147483000.0f) s = -2147483000.0f;
    int q = cast(int) s;
    return fnv1a64(h, cast(ulong)(cast(uint)q));
}

extern(C) ulong benchmark() {
    buildHallCostmap(&g_world);

    DWAParams params;
    RobotState robot;
    robot.x = 1.8f;
    robot.y = 6.0f;
    robot.theta = 0.05f;
    robot.v = 0.2f;
    robot.w = 0.0f;

    // Two sequential waypoints across the crowded pedestrian hall
    immutable float[2] goalXs = [21.8f, 3.0f];
    immutable float[2] goalYs = [6.2f, 2.5f];
    int wpIdx = 0;

    ulong hash = 14695981039346656037UL;
    float simTime = 0.0f;

    for (int step = 0; step < 90; ++step) {
        float gx = goalXs[wpIdx];
        float gy = goalYs[wpIdx];
        float dx = gx - robot.x;
        float dy = gy - robot.y;
        if (dx * dx + dy * dy < 0.85f && wpIdx == 0) {
            wpIdx = 1;
            gx = goalXs[wpIdx];
            gy = goalYs[wpIdx];
        }

        DWACommand cmd = selectVelocityCommand(&g_world, &robot, &params, gx, gy);

        // Advance robot using unicycle model
        robot.v = cmd.v;
        robot.w = cmd.w;
        robot.theta = wrapAngle(robot.theta + robot.w * params.dtCtrl);
        robot.x += robot.v * cosApprox(robot.theta) * params.dtCtrl;
        robot.y += robot.v * sinApprox(robot.theta) * params.dtCtrl;

        stepPedestrians(&g_world, params.dtCtrl, simTime);
        simTime += params.dtCtrl;

        hash = hashF32Quant(hash, robot.x, 10000.0f);
        hash = hashF32Quant(hash, robot.y, 10000.0f);
        hash = hashF32Quant(hash, cmd.v, 10000.0f);
        hash = hashF32Quant(hash, cmd.w, 10000.0f);
        hash = fnv1a64(hash, cast(ulong)cmd.admissibleCount);
    }

    return hash;
}
