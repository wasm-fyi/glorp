#ifndef HOMOGRAPHY_H
#define HOMOGRAPHY_H

#include <stdbool.h>

typedef struct {
    double fx, fy;
    double cx, cy;
    double tag_half; // half side length of square AprilTag/ArUco marker (meters)
} CameraIntrinsics;

typedef struct {
    double R[9]; // tag-to-camera rotation
    double t[3]; // tag center in camera frame
    double reproj_rmse_px;
} TagPose;

void project_tag_corners(const CameraIntrinsics *cam, const double R[9], const double t[3], double uv[8]);
bool estimate_tag_pose_homography_pnp(const CameraIntrinsics *cam, const double uv[8], TagPose *pose_out);

#endif
