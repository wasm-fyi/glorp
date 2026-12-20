#include "ibvs.h"
#include "linalg.h"
#include <math.h>

void compute_ibvs_twist(
    const CameraIntrinsics *cam,
    const double uv_curr[8],
    const double uv_goal[8],
    const double corner_depths[4],
    double lambda,
    double twist_out[6]
) {
    // Build 8x6 Image Interaction Matrix L_x and normalized feature error e = s - s*
    double L[8 * 6];
    double err[8];

    for (int i = 0; i < 4; i++) {
        double x = (uv_curr[i * 2 + 0] - cam->cx) / cam->fx;
        double y = (uv_curr[i * 2 + 1] - cam->cy) / cam->fy;
        double xg = (uv_goal[i * 2 + 0] - cam->cx) / cam->fx;
        double yg = (uv_goal[i * 2 + 1] - cam->cy) / cam->fy;
        double Z = corner_depths[i] > 0.08 ? corner_depths[i] : 0.08;
        double invZ = 1.0 / Z;

        err[i * 2 + 0] = x - xg;
        err[i * 2 + 1] = y - yg;

        int r0 = i * 2;
        L[r0 * 6 + 0] = -invZ;
        L[r0 * 6 + 1] = 0.0;
        L[r0 * 6 + 2] = x * invZ;
        L[r0 * 6 + 3] = x * y;
        L[r0 * 6 + 4] = -(1.0 + x * x);
        L[r0 * 6 + 5] = y;

        int r1 = i * 2 + 1;
        L[r1 * 6 + 0] = 0.0;
        L[r1 * 6 + 1] = -invZ;
        L[r1 * 6 + 2] = y * invZ;
        L[r1 * 6 + 3] = 1.0 + y * y;
        L[r1 * 6 + 4] = -x * y;
        L[r1 * 6 + 5] = -x;
    }

    // Damped least-squares: (L^T L + mu^2 I) * twist = -lambda * L^T * err
    double LTL[36], LTe[6];
    mat_mul_atb(L, L, LTL, 8, 6, 6);
    mat_mul_atb(L, err, LTe, 8, 6, 1);

    for (int i = 0; i < 6; i++) {
        LTL[i * 6 + i] += 1e-3;
        LTe[i] *= -lambda;
    }

    if (!solve_linear(6, LTL, LTe, twist_out)) {
        for (int i = 0; i < 6; i++) twist_out[i] = 0.0;
        return;
    }

    // Clamp linear & angular velocities to actuator limits
    const double max_v = 0.65;
    const double max_w = 1.10;
    for (int i = 0; i < 3; i++) {
        if (twist_out[i] > max_v) twist_out[i] = max_v;
        if (twist_out[i] < -max_v) twist_out[i] = -max_v;
        if (twist_out[i + 3] > max_w) twist_out[i + 3] = max_w;
        if (twist_out[i + 3] < -max_w) twist_out[i + 3] = -max_w;
    }
}
