module ransac;

import math_simd;
import epnp;

@nogc nothrow:

enum int NUM_LANDMARKS = 48;

struct RansacResult {
    Pose3D pose;
    int inlierCount;
    double rmsePx;
}

uint xorshift32(uint* s) {
    uint x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

double randUnit(uint* s) {
    return cast(double)(xorshift32(s) & 0x00ffffffu) / 16777216.0 - 0.5;
}

void generateFrameCorrespondences(
    int frameIdx,
    Vec3* pw,
    double* uObs,
    double* vObs,
    Pose3D* gtPose,
    double fx, double fy, double cx, double cy
) {
    uint rng = 0x13579BDFu ^ (cast(uint)frameIdx * 0x9E3779B9u);

    double yaw = -0.35 + 0.14 * cast(double)frameIdx;
    double pitch = 0.22 - 0.08 * cast(double)frameIdx;
    double roll = -0.15 + 0.06 * cast(double)frameIdx;
    eulerZYXToMat(yaw, pitch, roll, gtPose.R.ptr);
    gtPose.t[0] = -0.6 + 0.28 * cast(double)frameIdx;
    gtPose.t[1] = 0.35 - 0.12 * cast(double)frameIdx;
    gtPose.t[2] = 6.5 + 0.4 * cast(double)(frameIdx & 1);

    for (int i = 0; i < NUM_LANDMARKS; i++) {
        pw[i] = Vec3(
            randUnit(&rng) * 3.8,
            randUnit(&rng) * 3.0,
            randUnit(&rng) * 2.4
        );

        double xc = gtPose.R[0] * pw[i].x + gtPose.R[1] * pw[i].y + gtPose.R[2] * pw[i].z + gtPose.t[0];
        double yc = gtPose.R[3] * pw[i].x + gtPose.R[4] * pw[i].y + gtPose.R[5] * pw[i].z + gtPose.t[1];
        double zc = gtPose.R[6] * pw[i].x + gtPose.R[7] * pw[i].y + gtPose.R[8] * pw[i].z + gtPose.t[2];

        double u = fx * xc / zc + cx + randUnit(&rng) * 1.2;
        double v = fy * yc / zc + cy + randUnit(&rng) * 1.2;

        // Inject 14 gross visual outliers (~29%)
        if (i % 7 == 2 || i % 7 == 5) {
            u += (randUnit(&rng) >= 0.0 ? 140.0 : -140.0) + randUnit(&rng) * 80.0;
            v += (randUnit(&rng) >= 0.0 ? -110.0 : 110.0) + randUnit(&rng) * 80.0;
        }
        uObs[i] = u;
        vObs[i] = v;
    }
}

RansacResult solveEpnpRansac(
    EpnpWorkspace* ws,
    int frameIdx,
    const Vec3* pw,
    const double* uObs,
    const double* vObs,
    double fx, double fy, double cx, double cy
) {
    float[NUM_LANDMARKS] px_f, py_f, pz_f, u_f, v_f;
    for (int i = 0; i < NUM_LANDMARKS; i++) {
        px_f[i] = cast(float)pw[i].x;
        py_f[i] = cast(float)pw[i].y;
        pz_f[i] = cast(float)pw[i].z;
        u_f[i] = cast(float)uObs[i];
        v_f[i] = cast(float)vObs[i];
    }

    uint rng = 0xCAFEBABEu ^ (cast(uint)frameIdx * 0x85EBCA6Bu);
    RansacResult best;
    best.inlierCount = -1;
    best.rmsePx = 1e9;

    enum int SAMPLE_K = 6;
    enum float THRESH_SQ = 16.0f; // 4 px threshold

    for (int iter = 0; iter < 36; iter++) {
        int[SAMPLE_K] idx;
        for (int k = 0; k < SAMPLE_K; k++) {
            int cand;
            bool dup;
            do {
                cand = cast(int)(xorshift32(&rng) % cast(uint)NUM_LANDMARKS);
                dup = false;
                for (int j = 0; j < k; j++) {
                    if (idx[j] == cand) { dup = true; break; }
                }
            } while (dup);
            idx[k] = cand;
        }

        Vec3[SAMPLE_K] subPw;
        double[SAMPLE_K] subU, subV;
        for (int k = 0; k < SAMPLE_K; k++) {
            subPw[k] = pw[idx[k]];
            subU[k] = uObs[idx[k]];
            subV[k] = vObs[idx[k]];
        }

        Pose3D hyp;
        if (!solveEpnp(ws, SAMPLE_K, subPw.ptr, subU.ptr, subV.ptr, fx, fy, cx, cy, &hyp)) {
            continue;
        }

        float[9] rf;
        float[3] tf;
        for (int k = 0; k < 9; k++) rf[k] = cast(float)hyp.R[k];
        for (int k = 0; k < 3; k++) tf[k] = cast(float)hyp.t[k];

        int cnt = simdCountInliers4(
            NUM_LANDMARKS,
            px_f.ptr, py_f.ptr, pz_f.ptr,
            u_f.ptr, v_f.ptr,
            rf.ptr, tf.ptr,
            cast(float)fx, cast(float)fy, cast(float)cx, cast(float)cy,
            THRESH_SQ
        );

        if (cnt > best.inlierCount) {
            best.inlierCount = cnt;
            best.pose = hyp;
        }
    }

    // Polish pose using all consensus inliers + Gauss-Newton refinement
    Vec3[NUM_LANDMARKS] inlPw;
    double[NUM_LANDMARKS] inlU, inlV;
    int nInl = 0;
    for (int i = 0; i < NUM_LANDMARKS; i++) {
        double xc = best.pose.R[0] * pw[i].x + best.pose.R[1] * pw[i].y + best.pose.R[2] * pw[i].z + best.pose.t[0];
        double yc = best.pose.R[3] * pw[i].x + best.pose.R[4] * pw[i].y + best.pose.R[5] * pw[i].z + best.pose.t[1];
        double zc = best.pose.R[6] * pw[i].x + best.pose.R[7] * pw[i].y + best.pose.R[8] * pw[i].z + best.pose.t[2];
        if (zc > 0.1) {
            double du = (fx * xc / zc + cx) - uObs[i];
            double dv = (fy * yc / zc + cy) - vObs[i];
            if (du * du + dv * dv <= 16.0) {
                inlPw[nInl] = pw[i];
                inlU[nInl] = uObs[i];
                inlV[nInl] = vObs[i];
                nInl++;
            }
        }
    }

    if (nInl >= 6) {
        Pose3D polished;
        if (solveEpnp(ws, nInl, inlPw.ptr, inlU.ptr, inlV.ptr, fx, fy, cx, cy, &polished)) {
            refinePoseGN(nInl, inlPw.ptr, inlU.ptr, inlV.ptr, fx, fy, cx, cy, &polished);
            best.pose = polished;
            best.inlierCount = nInl;
            best.rmsePx = sqrt_d(evaluateReprojError(nInl, inlPw.ptr, inlU.ptr, inlV.ptr, fx, fy, cx, cy, &polished));
        }
    }

    return best;
}
