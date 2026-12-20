module math_simd;

import core.simd;
import ldc.intrinsics;

@nogc nothrow:

struct Vec3 {
    double x, y, z;
}

struct Pose3D {
    double[9] R; // row-major 3x3
    double[3] t;
}

pragma(inline, true)
double sqrt_d(double x) {
    return x > 0.0 ? llvm_sqrt(x) : 0.0;
}

pragma(inline, true)
double fabs_d(double x) {
    return llvm_fabs(x);
}

pragma(inline, true)
float fabs_f(float x) {
    return llvm_fabs(x);
}

double wrapPi(double x) {
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 6.28318530717958647692;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    return x;
}

double cos_d(double x) {
    enum double PI = 3.14159265358979323846;
    enum double HALF_PI = 1.57079632679489661923;
    x = wrapPi(x);
    double sign = 1.0;
    if (x > HALF_PI) {
        x = PI - x;
        sign = -1.0;
    } else if (x < -HALF_PI) {
        x = -PI - x;
        sign = -1.0;
    }
    double x2 = x * x;
    double c = 1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 +
        x2 * (-0.001388888888888889 + x2 * (0.0000248015873015873 - x2 * 0.000000275573192239859))));
    return sign * c;
}

double sin_d(double x) {
    enum double HALF_PI = 1.57079632679489661923;
    return cos_d(x - HALF_PI);
}

Vec3 v3Sub(Vec3 a, Vec3 b) {
    return Vec3(a.x - b.x, a.y - b.y, a.z - b.z);
}

Vec3 v3Add(Vec3 a, Vec3 b) {
    return Vec3(a.x + b.x, a.y + b.y, a.z + b.z);
}

Vec3 v3Scale(Vec3 a, double s) {
    return Vec3(a.x * s, a.y * s, a.z * s);
}

double v3Dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

double v3Dist2(Vec3 a, Vec3 b) {
    double dx = a.x - b.x;
    double dy = a.y - b.y;
    double dz = a.z - b.z;
    return dx * dx + dy * dy + dz * dz;
}

/// Build rotation matrix from Euler ZYX (yaw, pitch, roll)
void eulerZYXToMat(double yaw, double pitch, double roll, double* R) {
    double cy = cos_d(yaw), sy = sin_d(yaw);
    double cp = cos_d(pitch), sp = sin_d(pitch);
    double cr = cos_d(roll), sr = sin_d(roll);

    R[0] = cy * cp;
    R[1] = cy * sp * sr - sy * cr;
    R[2] = cy * sp * cr + sy * sr;
    R[3] = sy * cp;
    R[4] = sy * sp * sr + cy * cr;
    R[5] = sy * sp * cr - cy * sr;
    R[6] = -sp;
    R[7] = cp * sr;
    R[8] = cp * cr;
}

/// Symmetric Jacobi eigensolver for N x N matrix (row-major), returns ascending eigenvalues & column eigenvectors.
void jacobiSymEigen(int N, double* A, double* V, double* evals, int maxSweeps) {
    for (int i = 0; i < N * N; i++) V[i] = 0.0;
    for (int i = 0; i < N; i++) V[i * N + i] = 1.0;

    for (int sweep = 0; sweep < maxSweeps; sweep++) {
        double off = 0.0;
        for (int p = 0; p < N; p++) {
            for (int q = p + 1; q < N; q++) {
                off += fabs_d(A[p * N + q]);
            }
        }
        if (off < 1e-13) break;

        for (int p = 0; p < N - 1; p++) {
            for (int q = p + 1; q < N; q++) {
                double apq = A[p * N + q];
                if (fabs_d(apq) < 1e-15) continue;

                double app = A[p * N + p];
                double aqq = A[q * N + q];
                double tau = (aqq - app) / (2.0 * apq);
                double t;
                if (tau >= 0.0) {
                    t = 1.0 / (tau + sqrt_d(1.0 + tau * tau));
                } else {
                    t = -1.0 / (-tau + sqrt_d(1.0 + tau * tau));
                }
                double c = 1.0 / sqrt_d(1.0 + t * t);
                double s = t * c;

                A[p * N + p] = app - t * apq;
                A[q * N + q] = aqq + t * apq;
                A[p * N + q] = 0.0;
                A[q * N + p] = 0.0;

                for (int r = 0; r < N; r++) {
                    if (r == p || r == q) continue;
                    double arp = A[r * N + p];
                    double arq = A[r * N + q];
                    double nrp = c * arp - s * arq;
                    double nrq = s * arp + c * arq;
                    A[r * N + p] = nrp;
                    A[p * N + r] = nrp;
                    A[r * N + q] = nrq;
                    A[q * N + r] = nrq;
                }

                for (int r = 0; r < N; r++) {
                    double vrp = V[r * N + p];
                    double vrq = V[r * N + q];
                    V[r * N + p] = c * vrp - s * vrq;
                    V[r * N + q] = s * vrp + c * vrq;
                }
            }
        }
    }

    for (int i = 0; i < N; i++) {
        evals[i] = A[i * N + i];
    }

    // Sort eigenvalues ascending and reorder columns of V
    for (int i = 0; i < N - 1; i++) {
        int minIdx = i;
        for (int j = i + 1; j < N; j++) {
            if (evals[j] < evals[minIdx]) minIdx = j;
        }
        if (minIdx != i) {
            double tmp = evals[i];
            evals[i] = evals[minIdx];
            evals[minIdx] = tmp;
            for (int r = 0; r < N; r++) {
                double tv = V[r * N + i];
                V[r * N + i] = V[r * N + minIdx];
                V[r * N + minIdx] = tv;
            }
        }
    }
}

/// Solve small N x N linear system Ax = b via Gaussian elimination with partial pivoting.
bool solveLinearSystem(int N, double* A, double* b, double* x) {
    for (int k = 0; k < N; k++) {
        int piv = k;
        double maxV = fabs_d(A[k * N + k]);
        for (int i = k + 1; i < N; i++) {
            double v = fabs_d(A[i * N + k]);
            if (v > maxV) {
                maxV = v;
                piv = i;
            }
        }
        if (maxV < 1e-12) return false;
        if (piv != k) {
            for (int j = k; j < N; j++) {
                double tmp = A[k * N + j];
                A[k * N + j] = A[piv * N + j];
                A[piv * N + j] = tmp;
            }
            double tb = b[k];
            b[k] = b[piv];
            b[piv] = tb;
        }
        double inv = 1.0 / A[k * N + k];
        for (int i = k + 1; i < N; i++) {
            double f = A[i * N + k] * inv;
            for (int j = k; j < N; j++) {
                A[i * N + j] -= f * A[k * N + j];
            }
            b[i] -= f * b[k];
        }
    }
    for (int i = N - 1; i >= 0; i--) {
        double s = b[i];
        for (int j = i + 1; j < N; j++) {
            s -= A[i * N + j] * x[j];
        }
        x[i] = s / A[i * N + i];
    }
    return true;
}

/// SIMD128 4-wide dot/accum helper for accumulating float4 row contributions into M^T M (12x12).
void simdAccumOuter12(const float* row12, float* mtm12x12) {
    float4 r0 = void, r1 = void, r2 = void;
    foreach (k; 0 .. 4) {
        r0[k] = row12[k];
        r1[k] = row12[4 + k];
        r2[k] = row12[8 + k];
    }
    for (int i = 0; i < 12; i++) {
        float4 ri = row12[i];
        float4 c0 = ri * r0;
        float4 c1 = ri * r1;
        float4 c2 = ri * r2;
        int base = i * 12;
        foreach (k; 0 .. 4) {
            mtm12x12[base + k] += c0[k];
            mtm12x12[base + 4 + k] += c1[k];
            mtm12x12[base + 8 + k] += c2[k];
        }
    }
}

/// 4-wide SIMD reprojection error scoring for RANSAC inlier counting.
int simdCountInliers4(
    int n,
    const float* px, const float* py, const float* pz,
    const float* uObs, const float* vObs,
    const float* R, const float* t,
    float fx, float fy, float cx, float cy,
    float threshSq
) {
    int inliers = 0;
    float4 vfx = fx, vfy = fy, vcx = cx, vcy = cy;
    float4 vr0 = R[0], vr1 = R[1], vr2 = R[2];
    float4 vr3 = R[3], vr4 = R[4], vr5 = R[5];
    float4 vr6 = R[6], vr7 = R[7], vr8 = R[8];
    float4 vt0 = t[0], vt1 = t[1], vt2 = t[2];

    int i = 0;
    for (; i + 4 <= n; i += 4) {
        float4 xw = void, yw = void, zw = void, uo = void, vo = void;
        foreach (k; 0 .. 4) {
            xw[k] = px[i + k];
            yw[k] = py[i + k];
            zw[k] = pz[i + k];
            uo[k] = uObs[i + k];
            vo[k] = vObs[i + k];
        }
        float4 xc = vr0 * xw + vr1 * yw + vr2 * zw + vt0;
        float4 yc = vr3 * xw + vr4 * yw + vr5 * zw + vt1;
        float4 zc = vr6 * xw + vr7 * yw + vr8 * zw + vt2;
        foreach (k; 0 .. 4) {
            if (zc[k] > 0.1f) {
                float invZ = 1.0f / zc[k];
                float du = (vfx[k] * xc[k] * invZ + vcx[k]) - uo[k];
                float dv = (vfy[k] * yc[k] * invZ + vcy[k]) - vo[k];
                if (du * du + dv * dv <= threshSq) {
                    inliers++;
                }
            }
        }
    }
    for (; i < n; i++) {
        float xc = R[0] * px[i] + R[1] * py[i] + R[2] * pz[i] + t[0];
        float yc = R[3] * px[i] + R[4] * py[i] + R[5] * pz[i] + t[1];
        float zc = R[6] * px[i] + R[7] * py[i] + R[8] * pz[i] + t[2];
        if (zc > 0.1f) {
            float invZ = 1.0f / zc;
            float du = (fx * xc * invZ + cx) - uObs[i];
            float dv = (fy * yc * invZ + cy) - vObs[i];
            if (du * du + dv * dv <= threshSq) {
                inliers++;
            }
        }
    }
    return inliers;
}
