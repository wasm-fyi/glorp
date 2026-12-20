module main;

import math_simd;
import epnp;
import ransac;

@nogc nothrow:

__gshared EpnpWorkspace g_ws;

ulong fnv1a64(ulong h, ulong val) {
    for (int i = 0; i < 8; i++) {
        h ^= (val >> (i * 8)) & 0xffUL;
        h *= 1099511628211UL;
    }
    return h;
}

int quantD(double x, double scale) {
    double v = x * scale;
    if (v > 2147483520.0) return int.max;
    if (v < -2147483648.0) return int.min;
    return v >= 0.0 ? cast(int)(v + 0.5) : cast(int)(v - 0.5);
}

extern (C) ulong benchmark() {
    enum double FX = 615.0;
    enum double FY = 615.0;
    enum double CX = 320.0;
    enum double CY = 240.0;

    ulong hash = 14695981039346656037UL;
    Vec3[NUM_LANDMARKS] pw;
    double[NUM_LANDMARKS] uObs, vObs;
    Pose3D gtPose;

    for (int f = 0; f < 6; f++) {
        generateFrameCorrespondences(f, pw.ptr, uObs.ptr, vObs.ptr, &gtPose, FX, FY, CX, CY);
        RansacResult res = solveEpnpRansac(&g_ws, f, pw.ptr, uObs.ptr, vObs.ptr, FX, FY, CX, CY);

        for (int i = 0; i < 9; i++) {
            hash = fnv1a64(hash, cast(ulong)cast(long)quantD(res.pose.R[i], 10000.0));
        }
        for (int i = 0; i < 3; i++) {
            hash = fnv1a64(hash, cast(ulong)cast(long)quantD(res.pose.t[i], 10000.0));
        }
        hash = fnv1a64(hash, cast(ulong)res.inlierCount);
        hash = fnv1a64(hash, cast(ulong)cast(long)quantD(res.rmsePx, 1000.0));
    }

    return hash;
}
