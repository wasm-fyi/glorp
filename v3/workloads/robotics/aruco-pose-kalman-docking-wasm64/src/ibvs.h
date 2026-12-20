#ifndef IBVS_H
#define IBVS_H

#include "homography.h"

void compute_ibvs_twist(
    const CameraIntrinsics *cam,
    const double uv_curr[8],
    const double uv_goal[8],
    const double corner_depths[4],
    double lambda,
    double twist_out[6]
);

#endif
