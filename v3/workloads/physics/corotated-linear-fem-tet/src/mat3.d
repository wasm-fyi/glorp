module mat3;

@nogc nothrow:

struct Vec3 {
    double x, y, z;
}

struct Mat3 {
    // Column-major or row-major? Let's use row-major m[row * 3 + col] consistently.
    double[9] m;

    double at(size_t r, size_t c) const {
        return m[r * 3 + c];
    }

    void set(size_t r, size_t c, double v) {
        m[r * 3 + c] = v;
    }
}

Vec3 v3(double x, double y, double z) {
    Vec3 r;
    r.x = x;
    r.y = y;
    r.z = z;
    return r;
}

Vec3 v3Add(Vec3 a, Vec3 b) {
    return v3(a.x + b.x, a.y + b.y, a.z + b.z);
}

Vec3 v3Sub(Vec3 a, Vec3 b) {
    return v3(a.x - b.x, a.y - b.y, a.z - b.z);
}

Vec3 v3Scale(Vec3 a, double s) {
    return v3(a.x * s, a.y * s, a.z * s);
}

double v3Dot(Vec3 a, Vec3 b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

Vec3 v3Cross(Vec3 a, Vec3 b) {
    return v3(
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    );
}

double absD(double x) {
    return x < 0.0 ? -x : x;
}

// IEEE-754 exact square root via Newton-Raphson seeded from bit hack or LDC intrinsic
pragma(LDC_intrinsic, "llvm.sqrt.f64")
double sqrtD(double x) pure;

Mat3 mat3Identity() {
    Mat3 r;
    r.m = [1.0, 0.0, 0.0,
           0.0, 1.0, 0.0,
           0.0, 0.0, 1.0];
    return r;
}

Mat3 mat3Zero() {
    Mat3 r;
    r.m = [0.0, 0.0, 0.0,
           0.0, 0.0, 0.0,
           0.0, 0.0, 0.0];
    return r;
}

Mat3 mat3FromCols(Vec3 c0, Vec3 c1, Vec3 c2) {
    Mat3 r;
    r.m[0] = c0.x; r.m[1] = c1.x; r.m[2] = c2.x;
    r.m[3] = c0.y; r.m[4] = c1.y; r.m[5] = c2.y;
    r.m[6] = c0.z; r.m[7] = c1.z; r.m[8] = c2.z;
    return r;
}

Mat3 mat3Transpose(const ref Mat3 a) {
    Mat3 r;
    r.m[0] = a.m[0]; r.m[1] = a.m[3]; r.m[2] = a.m[6];
    r.m[3] = a.m[1]; r.m[4] = a.m[4]; r.m[5] = a.m[7];
    r.m[6] = a.m[2]; r.m[7] = a.m[5]; r.m[8] = a.m[8];
    return r;
}

Mat3 mat3Mul(const ref Mat3 a, const ref Mat3 b) {
    Mat3 r;
    foreach (i; 0 .. 3) {
        size_t row = i * 3;
        double a0 = a.m[row + 0];
        double a1 = a.m[row + 1];
        double a2 = a.m[row + 2];
        r.m[row + 0] = a0 * b.m[0] + a1 * b.m[3] + a2 * b.m[6];
        r.m[row + 1] = a0 * b.m[1] + a1 * b.m[4] + a2 * b.m[7];
        r.m[row + 2] = a0 * b.m[2] + a1 * b.m[5] + a2 * b.m[8];
    }
    return r;
}

Mat3 mat3MulTransB(const ref Mat3 a, const ref Mat3 b) {
    Mat3 r;
    foreach (i; 0 .. 3) {
        size_t row = i * 3;
        double a0 = a.m[row + 0];
        double a1 = a.m[row + 1];
        double a2 = a.m[row + 2];
        r.m[row + 0] = a0 * b.m[0] + a1 * b.m[1] + a2 * b.m[2];
        r.m[row + 1] = a0 * b.m[3] + a1 * b.m[4] + a2 * b.m[5];
        r.m[row + 2] = a0 * b.m[6] + a1 * b.m[7] + a2 * b.m[8];
    }
    return r;
}

Mat3 mat3TransAMul(const ref Mat3 a, const ref Mat3 b) {
    Mat3 r;
    foreach (i; 0 .. 3) {
        double a0 = a.m[0 * 3 + i];
        double a1 = a.m[1 * 3 + i];
        double a2 = a.m[2 * 3 + i];
        r.m[i * 3 + 0] = a0 * b.m[0] + a1 * b.m[3] + a2 * b.m[6];
        r.m[i * 3 + 1] = a0 * b.m[1] + a1 * b.m[4] + a2 * b.m[7];
        r.m[i * 3 + 2] = a0 * b.m[2] + a1 * b.m[5] + a2 * b.m[8];
    }
    return r;
}

Vec3 mat3MulVec(const ref Mat3 a, Vec3 v) {
    return v3(
        a.m[0] * v.x + a.m[1] * v.y + a.m[2] * v.z,
        a.m[3] * v.x + a.m[4] * v.y + a.m[5] * v.z,
        a.m[6] * v.x + a.m[7] * v.y + a.m[8] * v.z
    );
}

double mat3Det(const ref Mat3 a) {
    return a.m[0] * (a.m[4] * a.m[8] - a.m[5] * a.m[7])
         - a.m[1] * (a.m[3] * a.m[8] - a.m[5] * a.m[6])
         + a.m[2] * (a.m[3] * a.m[7] - a.m[4] * a.m[6]);
}

Mat3 mat3Inv(const ref Mat3 a) {
    double c00 = a.m[4] * a.m[8] - a.m[5] * a.m[7];
    double c01 = a.m[5] * a.m[6] - a.m[3] * a.m[8];
    double c02 = a.m[3] * a.m[7] - a.m[4] * a.m[6];
    double det = a.m[0] * c00 + a.m[1] * c01 + a.m[2] * c02;
    double invDet = 1.0 / det;

    Mat3 r;
    r.m[0] = c00 * invDet;
    r.m[1] = (a.m[2] * a.m[7] - a.m[1] * a.m[8]) * invDet;
    r.m[2] = (a.m[1] * a.m[5] - a.m[2] * a.m[4]) * invDet;
    r.m[3] = c01 * invDet;
    r.m[4] = (a.m[0] * a.m[8] - a.m[2] * a.m[6]) * invDet;
    r.m[5] = (a.m[2] * a.m[3] - a.m[0] * a.m[5]) * invDet;
    r.m[6] = c02 * invDet;
    r.m[7] = (a.m[1] * a.m[6] - a.m[0] * a.m[7]) * invDet;
    r.m[8] = (a.m[0] * a.m[4] - a.m[1] * a.m[3]) * invDet;
    return r;
}

double mat3DoubleDot(const ref Mat3 a, const ref Mat3 b) {
    double s = 0.0;
    foreach (i; 0 .. 9) s += a.m[i] * b.m[i];
    return s;
}

struct SVD3 {
    Mat3 U;
    Vec3 sigma;
    Mat3 V;
}

// Symmetric 3x3 Jacobi eigensolver for S = V * diag(evals) * V^T
private void symEigen3(ref double[6] sym, out Mat3 V, out double[3] evals) {
    // sym = [s00, s11, s22, s01, s02, s12]
    double[9] a;
    a[0] = sym[0]; a[1] = sym[3]; a[2] = sym[4];
    a[3] = sym[3]; a[4] = sym[1]; a[5] = sym[5];
    a[6] = sym[4]; a[7] = sym[5]; a[8] = sym[2];

    V = mat3Identity();

    enum int[3] P_IDX = [0, 0, 1];
    enum int[3] Q_IDX = [1, 2, 2];

    foreach (sweep; 0 .. 8) {
        double off = absD(a[1]) + absD(a[2]) + absD(a[5]);
        if (off < 1e-15) break;

        foreach (pair; 0 .. 3) {
            int p = P_IDX[pair];
            int q = Q_IDX[pair];
            double apq = a[p * 3 + q];
            if (absD(apq) < 1e-16) continue;

            double app = a[p * 3 + p];
            double aqq = a[q * 3 + q];
            double tau = (aqq - app) / (2.0 * apq);
            double t;
            if (tau >= 0.0) {
                t = 1.0 / (tau + sqrtD(1.0 + tau * tau));
            } else {
                t = -1.0 / (-tau + sqrtD(1.0 + tau * tau));
            }
            double c = 1.0 / sqrtD(1.0 + t * t);
            double s = t * c;

            // Update symmetric matrix A <- G^T A G
            a[p * 3 + p] = app - t * apq;
            a[q * 3 + q] = aqq + t * apq;
            a[p * 3 + q] = 0.0;
            a[q * 3 + p] = 0.0;

            int r = 3 - p - q;
            double arp = a[r * 3 + p];
            double arq = a[r * 3 + q];
            double nrp = c * arp - s * arq;
            double nrq = s * arp + c * arq;
            a[r * 3 + p] = nrp; a[p * 3 + r] = nrp;
            a[r * 3 + q] = nrq; a[q * 3 + r] = nrq;

            // Accumulate eigenvectors V <- V * G
            foreach (row; 0 .. 3) {
                double vp = V.m[row * 3 + p];
                double vq = V.m[row * 3 + q];
                V.m[row * 3 + p] = c * vp - s * vq;
                V.m[row * 3 + q] = s * vp + c * vq;
            }
        }
    }

    evals[0] = a[0];
    evals[1] = a[4];
    evals[2] = a[8];

    // Sort eigenvalues descending so sigma_0 >= sigma_1 >= sigma_2
    foreach (i; 0 .. 2) {
        int best = i;
        foreach (j; i + 1 .. 3) {
            if (evals[j] > evals[best]) best = j;
        }
        if (best != i) {
            double tmp = evals[i];
            evals[i] = evals[best];
            evals[best] = tmp;
            foreach (row; 0 .. 3) {
                double tv = V.m[row * 3 + i];
                V.m[row * 3 + i] = V.m[row * 3 + best];
                V.m[row * 3 + best] = tv;
            }
        }
    }

    // Ensure det(V) = +1
    if (mat3Det(V) < 0.0) {
        V.m[2] = -V.m[2];
        V.m[5] = -V.m[5];
        V.m[8] = -V.m[8];
    }
}

private Vec3 normalizeOrFallback(Vec3 v, Vec3 fallback) {
    double n2 = v3Dot(v, v);
    if (n2 > 1e-24) {
        double invN = 1.0 / sqrtD(n2);
        return v3Scale(v, invN);
    }
    return fallback;
}

// Rotation-variant 3x3 SVD: F = U * diag(sigma) * V^T with det(U) = det(V) = +1.
// If det(F) < 0, sigma.z is negative (inversion-safe!).
SVD3 computeSVD3(const ref Mat3 F) {
    Mat3 FtF = mat3TransAMul(F, F);
    double[6] sym;
    sym[0] = FtF.m[0];
    sym[1] = FtF.m[4];
    sym[2] = FtF.m[8];
    sym[3] = 0.5 * (FtF.m[1] + FtF.m[3]);
    sym[4] = 0.5 * (FtF.m[2] + FtF.m[6]);
    sym[5] = 0.5 * (FtF.m[5] + FtF.m[7]);

    Mat3 V;
    double[3] evals;
    symEigen3(sym, V, evals);

    Mat3 B = mat3Mul(F, V);
    Vec3 b0 = v3(B.m[0], B.m[3], B.m[6]);
    Vec3 b1 = v3(B.m[1], B.m[4], B.m[7]);
    Vec3 b2 = v3(B.m[2], B.m[5], B.m[8]);

    double s0 = sqrtD(v3Dot(b0, b0));
    Vec3 u0 = normalizeOrFallback(b0, v3(1.0, 0.0, 0.0));

    // Gram-Schmidt orthogonalize b1 against u0 for high accuracy
    Vec3 b1Ortho = v3Sub(b1, v3Scale(u0, v3Dot(u0, b1)));
    double s1 = sqrtD(v3Dot(b1Ortho, b1Ortho));
    Vec3 u1;
    if (s1 > 1e-12) {
        u1 = v3Scale(b1Ortho, 1.0 / s1);
    } else {
        Vec3 cand = absD(u0.x) < 0.9 ? v3(1.0, 0.0, 0.0) : v3(0.0, 1.0, 0.0);
        u1 = normalizeOrFallback(v3Sub(cand, v3Scale(u0, v3Dot(u0, cand))), v3(0.0, 1.0, 0.0));
    }

    // u2 = u0 x u1 guarantees det(U) = +1 automatically
    Vec3 u2 = v3Cross(u0, u1);
    double s2 = v3Dot(b2, u2);

    SVD3 res;
    res.U = mat3FromCols(u0, u1, u2);
    res.V = V;
    res.sigma = v3(s0, s1, s2);
    return res;
}

// Compute exact polar rotation R = U * V^T from 3x3 SVD (guaranteed SO(3): R^T R = I, det(R) = +1)
Mat3 polarRotation(const ref Mat3 F) {
    SVD3 svd = computeSVD3(F);
    Mat3 R = mat3MulTransB(svd.U, svd.V);

    // One Newton-Schulz orthogonality polish step: R <- 0.5 * R * (3I - R^T R)
    Mat3 RtR = mat3TransAMul(R, R);
    Mat3 corr;
    corr.m[0] = 0.5 * (3.0 - RtR.m[0]);
    corr.m[1] = -0.5 * RtR.m[1];
    corr.m[2] = -0.5 * RtR.m[2];
    corr.m[3] = -0.5 * RtR.m[3];
    corr.m[4] = 0.5 * (3.0 - RtR.m[4]);
    corr.m[5] = -0.5 * RtR.m[5];
    corr.m[6] = -0.5 * RtR.m[6];
    corr.m[7] = -0.5 * RtR.m[7];
    corr.m[8] = 0.5 * (3.0 - RtR.m[8]);
    return mat3Mul(R, corr);
}

// Deterministic Rodrigues rotation matrix from unit axis and (cosA, sinA)
Mat3 rodriguesRotation(Vec3 axis, double cosA, double sinA) {
    double invLen = 1.0 / sqrtD(v3Dot(axis, axis));
    double x = axis.x * invLen;
    double y = axis.y * invLen;
    double z = axis.z * invLen;
    double c = cosA;
    double s = sinA;
    double t = 1.0 - c;

    Mat3 R;
    R.m[0] = t * x * x + c;     R.m[1] = t * x * y - s * z; R.m[2] = t * x * z + s * y;
    R.m[3] = t * x * y + s * z; R.m[4] = t * y * y + c;     R.m[5] = t * y * z - s * x;
    R.m[6] = t * x * z - s * y; R.m[7] = t * y * z + s * x; R.m[8] = t * z * z + c;
    return R;
}
