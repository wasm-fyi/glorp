#include "homography.h"
#include "linalg.h"
#include <math.h>

static void get_tag_corners_3d(double h, double pts[4][3]) {
    pts[0][0] = -h; pts[0][1] = -h; pts[0][2] = 0.0;
    pts[1][0] =  h; pts[1][1] = -h; pts[1][2] = 0.0;
    pts[2][0] =  h; pts[2][1] =  h; pts[2][2] = 0.0;
    pts[3][0] = -h; pts[3][1] =  h; pts[3][2] = 0.0;
}

void project_tag_corners(const CameraIntrinsics *cam, const double R[9], const double t[3], double uv[8]) {
    double pts[4][3];
    get_tag_corners_3d(cam->tag_half, pts);
    for (int i = 0; i < 4; i++) {
        double xc = R[0] * pts[i][0] + R[1] * pts[i][1] + R[2] * pts[i][2] + t[0];
        double yc = R[3] * pts[i][0] + R[4] * pts[i][1] + R[5] * pts[i][2] + t[1];
        double zc = R[6] * pts[i][0] + R[7] * pts[i][1] + R[8] * pts[i][2] + t[2];
        double inv_z = (zc > 1e-4) ? (1.0 / zc) : 1e4;
        uv[i * 2 + 0] = cam->fx * (xc * inv_z) + cam->cx;
        uv[i * 2 + 1] = cam->fy * (yc * inv_z) + cam->cy;
    }
}

// 4-point planar homography (normalized image coordinates -> metric tag plane) + Gauss-Newton PnP refinement
bool estimate_tag_pose_homography_pnp(const CameraIntrinsics *cam, const double uv[8], TagPose *pose_out) {
    double h = cam->tag_half;
    double obj_xy[4][2] = {
        { -h, -h },
        {  h, -h },
        {  h,  h },
        { -h,  h },
    };

    // Convert pixel coordinates to normalized image plane coordinates (x_n, y_n)
    double xn[4], yn[4];
    for (int i = 0; i < 4; i++) {
        xn[i] = (uv[i * 2 + 0] - cam->cx) / cam->fx;
        yn[i] = (uv[i * 2 + 1] - cam->cy) / cam->fy;
    }

    // Solve 8x8 linear DLT system for homography H (with H[2,2] = 1.0)
    // x_n = (h00*X + h01*Y + h02) / (h20*X + h21*Y + 1)
    // y_n = (h10*X + h11*Y + h12) / (h20*X + h21*Y + 1)
    double A[64];
    double b[8];
    mat_zero(A, 8, 8);
    for (int i = 0; i < 4; i++) {
        double X = obj_xy[i][0];
        double Y = obj_xy[i][1];
        double u = xn[i];
        double v = yn[i];

        int r0 = i * 2;
        A[r0 * 8 + 0] = X; A[r0 * 8 + 1] = Y; A[r0 * 8 + 2] = 1.0;
        A[r0 * 8 + 6] = -u * X; A[r0 * 8 + 7] = -u * Y;
        b[r0] = u;

        int r1 = i * 2 + 1;
        A[r1 * 8 + 3] = X; A[r1 * 8 + 4] = Y; A[r1 * 8 + 5] = 1.0;
        A[r1 * 8 + 6] = -v * X; A[r1 * 8 + 7] = -v * Y;
        b[r1] = v;
    }

    double hv[8];
    if (!solve_linear(8, A, b, hv)) return false;

    // H maps tag plane (X, Y, 1) -> normalized camera ray (x_n, y_n, 1) = lambda * [r1 r2 t]
    double c1[3] = { hv[0], hv[3], hv[6] };
    double c2[3] = { hv[1], hv[4], hv[7] };
    double t0[3] = { hv[2], hv[5], 1.0 };

    double n1 = sqrt(c1[0] * c1[0] + c1[1] * c1[1] + c1[2] * c1[2]);
    double n2 = sqrt(c2[0] * c2[0] + c2[1] * c2[1] + c2[2] * c2[2]);
    double scale = 0.5 * (n1 + n2);
    if (scale < 1e-10) return false;
    double inv_s = 1.0 / scale;

    if (t0[2] < 0.0) inv_s = -inv_s; // Enforce tag in front of camera (+Z)

    double r1[3] = { c1[0] * inv_s, c1[1] * inv_s, c1[2] * inv_s };
    double r2[3] = { c2[0] * inv_s, c2[1] * inv_s, c2[2] * inv_s };
    double t_est[3] = { t0[0] * inv_s, t0[1] * inv_s, t0[2] * inv_s };

    double r3[3] = {
        r1[1] * r2[2] - r1[2] * r2[1],
        r1[2] * r2[0] - r1[0] * r2[2],
        r1[0] * r2[1] - r1[1] * r2[0],
    };

    double R_est[9] = {
        r1[0], r2[0], r3[0],
        r1[1], r2[1], r3[1],
        r1[2], r2[2], r3[2],
    };
    orthonormalize_so3(R_est);

    // 4-iteration Levenberg-Marquardt / damped Gauss-Newton PnP refinement on SE(3)
    double rvec[3];
    rot_to_rodrigues(R_est, rvec);
    double state[6] = { rvec[0], rvec[1], rvec[2], t_est[0], t_est[1], t_est[2] };

    for (int gn = 0; gn < 4; gn++) {
        double R_cur[9];
        rodrigues_to_rot(state, R_cur);
        double uv_pred[8];
        project_tag_corners(cam, R_cur, &state[3], uv_pred);

        double J[8 * 6];
        double res[8];
        for (int k = 0; k < 8; k++) res[k] = uv[k] - uv_pred[k];

        // Numerical Jacobian in SE(3) tangent coordinates
        const double eps = 1e-6;
        for (int p = 0; p < 6; p++) {
            double st_p[6];
            for (int k = 0; k < 6; k++) st_p[k] = state[k];
            st_p[p] += eps;
            double R_p[9], uv_p[8];
            rodrigues_to_rot(st_p, R_p);
            project_tag_corners(cam, R_p, &st_p[3], uv_p);
            for (int k = 0; k < 8; k++) {
                J[k * 6 + p] = (uv_p[k] - uv_pred[k]) / eps;
            }
        }

        double JTJ[36], JTr[6], delta[6];
        mat_mul_atb(J, J, JTJ, 8, 6, 6);
        mat_mul_atb(J, res, JTr, 8, 6, 1);
        for (int k = 0; k < 6; k++) JTJ[k * 6 + k] += 1e-5;
        if (!solve_linear(6, JTJ, JTr, delta)) break;

        for (int k = 0; k < 6; k++) state[k] += delta[k];
    }

    rodrigues_to_rot(state, pose_out->R);
    pose_out->t[0] = state[3];
    pose_out->t[1] = state[4];
    pose_out->t[2] = state[5];

    double uv_final[8];
    project_tag_corners(cam, pose_out->R, pose_out->t, uv_final);
    double sq_err = 0.0;
    for (int k = 0; k < 8; k++) {
        double d = uv[k] - uv_final[k];
        sq_err += d * d;
    }
    pose_out->reproj_rmse_px = sqrt(sq_err / 4.0);
    return true;
}
