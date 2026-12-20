module hinge;

import vecmath;

extern(C) @nogc nothrow:

struct RigidBody {
    Vec3 pos;
    Vec3 vel;
    Quat rot;
    Vec3 omega;
    double invMass = 0.0;
    Vec3 invInertiaBody;
    Mat3 invInertiaWorld;
}

void body_update_inertia(RigidBody* b) {
    if (b.invMass <= 0.0 && v_norm_sq(b.invInertiaBody) <= 0.0) {
        for (int i = 0; i < 9; i++) b.invInertiaWorld.m[i] = 0.0;
        return;
    }
    Mat3 R = mat3_from_quat(b.rot);
    // R * diag(invI) * R^T
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            b.invInertiaWorld.m[r * 3 + c] =
                R.m[r * 3 + 0] * b.invInertiaBody.x * R.m[c * 3 + 0] +
                R.m[r * 3 + 1] * b.invInertiaBody.y * R.m[c * 3 + 1] +
                R.m[r * 3 + 2] * b.invInertiaBody.z * R.m[c * 3 + 2];
        }
    }
}

struct HingeJoint {
    uint bodyA;
    uint bodyB;
    Vec3 anchorA;
    Vec3 anchorB;
    Vec3 axisA;
    Vec3 axisB;
    Vec3 refA;     // Orthogonal reference vector in A for angle measurement
    Vec3 perpA;    // axisA x refA
    Vec3 refB;     // Orthogonal reference vector in B

    bool enableLimits = false;
    double minAngle = -PI;
    double maxAngle = PI;
    double restitution = 0.0;

    bool enableMotor = false;
    bool servoMode = false;
    double targetAngle = 0.0;
    double servoKp = 18.0;
    double targetOmega = 0.0;
    double maxTorque = 0.0;

    // Precomputed 5-row Jacobian constraint state & accumulated impulses
    Vec3 rA;
    Vec3 rB;
    Vec3 uA;
    Vec3 vA;
    Vec3 hAxis;
    Mat3 kPosInv;
    double[4] kAngInv; // 2x2 inverse effective mass for rows 3..4
    double kHinge = 0.0;
    Vec3 biasPos;
    double[2] biasAng;
    double angle = 0.0;
    int limitState = 0; // -1 lower, 0 free, +1 upper
    double limitBias = 0.0;
    double lambdaLimit = 0.0;
    double lambdaMotor = 0.0;
    double posErrMag = 0.0;
}

void build_ortho_tangent(Vec3 axis, Vec3* u, Vec3* v) {
    Vec3 t = m_fabs(axis.x) < 0.7 ? Vec3(1.0, 0.0, 0.0) : Vec3(0.0, 1.0, 0.0);
    *u = v_unit(v_cross(axis, t));
    *v = v_cross(axis, *u);
}

// Solves 3x3 symmetric positive-definite linear system A * x = b.
bool solve3x3(ref const double[9] A, ref const double[3] b, double* x) {
    double[9] M;
    double[3] rhs;
    for (int i = 0; i < 9; i++) M[i] = A[i];
    for (int i = 0; i < 3; i++) rhs[i] = b[i];

    for (int k = 0; k < 3; k++) {
        int piv = k;
        double maxV = m_fabs(M[k * 3 + k]);
        for (int r = k + 1; r < 3; r++) {
            double v = m_fabs(M[r * 3 + k]);
            if (v > maxV) { maxV = v; piv = r; }
        }
        if (maxV < 1e-18) {
            x[0] = 0.0; x[1] = 0.0; x[2] = 0.0;
            return false;
        }
        if (piv != k) {
            for (int c = 0; c < 3; c++) {
                double tmp = M[k * 3 + c];
                M[k * 3 + c] = M[piv * 3 + c];
                M[piv * 3 + c] = tmp;
            }
            double tr = rhs[k]; rhs[k] = rhs[piv]; rhs[piv] = tr;
        }
        double invD = 1.0 / M[k * 3 + k];
        for (int r = k + 1; r < 3; r++) {
            double f = M[r * 3 + k] * invD;
            for (int c = k; c < 3; c++) M[r * 3 + c] -= f * M[k * 3 + c];
            rhs[r] -= f * rhs[k];
        }
    }
    for (int i = 2; i >= 0; i--) {
        double s = rhs[i];
        for (int j = i + 1; j < 3; j++) s -= M[i * 3 + j] * x[j];
        x[i] = s / M[i * 3 + i];
    }
    return true;
}

void invert3x3(ref const double[9] A, Mat3* outInv) {
    double[3] e0 = [1.0, 0.0, 0.0];
    double[3] e1 = [0.0, 1.0, 0.0];
    double[3] e2 = [0.0, 0.0, 1.0];
    double[3] c0, c1, c2;
    solve3x3(A, e0, c0.ptr);
    solve3x3(A, e1, c1.ptr);
    solve3x3(A, e2, c2.ptr);
    outInv.m[0] = c0[0]; outInv.m[1] = c1[0]; outInv.m[2] = c2[0];
    outInv.m[3] = c0[1]; outInv.m[4] = c1[1]; outInv.m[5] = c2[1];
    outInv.m[6] = c0[2]; outInv.m[7] = c1[2]; outInv.m[8] = c2[2];
}

// Computes -[r]_x * invI * [r]_x contribution to 3x3 positional effective mass.
void add_skew_inertia(Vec3 r, ref const Mat3 invI, double* K) {
    // [r]_x columns are r x e_j; K += ([r]_x)^T * invI * [r]_x = -[r]_x * invI * [r]_x
    Vec3[3] cols = [
        Vec3(0.0, r.z, -r.y),
        Vec3(-r.z, 0.0, r.x),
        Vec3(r.y, -r.x, 0.0)
    ];
    Vec3[3] ic;
    for (int j = 0; j < 3; j++) ic[j] = mat3_mul_vec(invI, cols[j]);
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) {
            K[i * 3 + j] += v_dot(cols[i], ic[j]);
        }
    }
}

void hinge_prepare(HingeJoint* j, RigidBody* bodies, double dt) {
    RigidBody* A = &bodies[j.bodyA];
    RigidBody* B = &bodies[j.bodyB];

    j.rA = q_rot(A.rot, j.anchorA);
    j.rB = q_rot(B.rot, j.anchorB);

    Vec3 pA = v_add(A.pos, j.rA);
    Vec3 pB = v_add(B.pos, j.rB);
    Vec3 posErr = v_sub(pB, pA);
    j.posErrMag = v_norm(posErr);

    double invDt = 1.0 / dt;
    double baumgarte = 0.20;
    j.biasPos = v_scale(posErr, baumgarte * invDt);

    // Rows 0..2: 3x3 effective mass K_pos
    double[9] K3;
    double mSum = A.invMass + B.invMass;
    for (int i = 0; i < 9; i++) K3[i] = 0.0;
    K3[0] = mSum; K3[4] = mSum; K3[8] = mSum;
    add_skew_inertia(j.rA, A.invInertiaWorld, K3.ptr);
    add_skew_inertia(j.rB, B.invInertiaWorld, K3.ptr);
    invert3x3(K3, &j.kPosInv);

    // Rows 3..4: 2-axis angular alignment perpendicular to hinge axis
    Vec3 aA = q_rot(A.rot, j.axisA);
    Vec3 aB = q_rot(B.rot, j.axisB);
    j.uA = q_rot(A.rot, j.refA);
    j.vA = q_rot(A.rot, j.perpA);
    j.hAxis = v_unit(v_add(aA, aB));

    // Alignment error vector along cross(aB, aA) projected onto (uA, vA)
    Vec3 cErr = v_cross(aA, aB);
    j.biasAng[0] = baumgarte * invDt * v_dot(cErr, j.uA);
    j.biasAng[1] = baumgarte * invDt * v_dot(cErr, j.vA);

    Vec3 iuA = mat3_mul_vec(A.invInertiaWorld, j.uA);
    Vec3 ivA = mat3_mul_vec(A.invInertiaWorld, j.vA);
    Vec3 iuB = mat3_mul_vec(B.invInertiaWorld, j.uA);
    Vec3 ivB = mat3_mul_vec(B.invInertiaWorld, j.vA);

    double k00 = v_dot(j.uA, v_add(iuA, iuB));
    double k01 = v_dot(j.uA, v_add(ivA, ivB));
    double k11 = v_dot(j.vA, v_add(ivA, ivB));
    double det = k00 * k11 - k01 * k01;
    if (det > 1e-18) {
        double invDet = 1.0 / det;
        j.kAngInv[0] = k11 * invDet;
        j.kAngInv[1] = -k01 * invDet;
        j.kAngInv[2] = -k01 * invDet;
        j.kAngInv[3] = k00 * invDet;
    } else {
        j.kAngInv[0] = 0.0; j.kAngInv[1] = 0.0; j.kAngInv[2] = 0.0; j.kAngInv[3] = 0.0;
    }

    // Effective inertia along hinge axis (for limits and motor)
    Vec3 ihA = mat3_mul_vec(A.invInertiaWorld, j.hAxis);
    Vec3 ihB = mat3_mul_vec(B.invInertiaWorld, j.hAxis);
    double invIh = v_dot(j.hAxis, v_add(ihA, ihB));
    j.kHinge = invIh > 1e-18 ? (1.0 / invIh) : 0.0;

    // Measure current signed hinge angle theta in [-pi, pi]
    Vec3 refBWorld = q_rot(B.rot, j.refB);
    double cx = v_dot(refBWorld, j.uA);
    double cy = v_dot(refBWorld, j.vA);
    j.angle = m_atan2(cy, cx);

    // Check limits
    j.limitState = 0;
    j.limitBias = 0.0;
    j.lambdaLimit = 0.0;
    j.lambdaMotor = 0.0;
    if (j.enableLimits) {
        double relW = v_dot(v_sub(B.omega, A.omega), j.hAxis);
        if (j.angle <= j.minAngle) {
            j.limitState = -1;
            double pen = j.minAngle - j.angle;
            double bounce = (relW < -0.5) ? (-j.restitution * relW) : 0.0;
            double posCorr = 0.25 * invDt * (pen > 0.0 ? pen : 0.0);
            j.limitBias = posCorr > bounce ? posCorr : bounce;
        } else if (j.angle >= j.maxAngle) {
            j.limitState = 1;
            double pen = j.angle - j.maxAngle;
            double bounce = (relW > 0.5) ? (-j.restitution * relW) : 0.0;
            double posCorr = 0.25 * invDt * (pen > 0.0 ? pen : 0.0);
            j.limitBias = -(posCorr > bounce ? posCorr : bounce);
        }
    }
}

void hinge_solve_velocity(HingeJoint* j, RigidBody* bodies, double dt) {
    RigidBody* A = &bodies[j.bodyA];
    RigidBody* B = &bodies[j.bodyB];

    // 1. Motor / angular servo row (torque-clamped)
    if (j.enableMotor && j.kHinge > 0.0) {
        double wTarget = j.targetOmega;
        if (j.servoMode) {
            double maxSpd = m_fabs(j.targetOmega) > 1e-6 ? m_fabs(j.targetOmega) : 8.0;
            wTarget = m_clamp(j.servoKp * (j.targetAngle - j.angle), -maxSpd, maxSpd);
        }
        double relW = v_dot(v_sub(B.omega, A.omega), j.hAxis);
        double dLam = j.kHinge * (wTarget - relW);
        double maxImp = j.maxTorque * dt;
        double oldLam = j.lambdaMotor;
        double newLam = m_clamp(oldLam + dLam, -maxImp, maxImp);
        dLam = newLam - oldLam;
        j.lambdaMotor = newLam;

        Vec3 angImp = v_scale(j.hAxis, dLam);
        A.omega = v_sub(A.omega, mat3_mul_vec(A.invInertiaWorld, angImp));
        B.omega = v_add(B.omega, mat3_mul_vec(B.invInertiaWorld, angImp));
    }

    // 2. Angular limit row (unilateral LCP)
    if (j.limitState != 0 && j.kHinge > 0.0) {
        double relW = v_dot(v_sub(B.omega, A.omega), j.hAxis);
        double dLam = j.kHinge * (j.limitBias - relW);
        double oldLam = j.lambdaLimit;
        double newLam = oldLam + dLam;
        if (j.limitState < 0 && newLam < 0.0) newLam = 0.0;
        if (j.limitState > 0 && newLam > 0.0) newLam = 0.0;
        dLam = newLam - oldLam;
        j.lambdaLimit = newLam;

        Vec3 angImp = v_scale(j.hAxis, dLam);
        A.omega = v_sub(A.omega, mat3_mul_vec(A.invInertiaWorld, angImp));
        B.omega = v_add(B.omega, mat3_mul_vec(B.invInertiaWorld, angImp));
    }

    // 3. Rows 3..4: 2-axis hinge alignment
    {
        Vec3 relW = v_sub(B.omega, A.omega);
        double rhs0 = -(v_dot(relW, j.uA) + j.biasAng[0]);
        double rhs1 = -(v_dot(relW, j.vA) + j.biasAng[1]);
        double l0 = j.kAngInv[0] * rhs0 + j.kAngInv[1] * rhs1;
        double l1 = j.kAngInv[2] * rhs0 + j.kAngInv[3] * rhs1;
        Vec3 angImp = v_add(v_scale(j.uA, l0), v_scale(j.vA, l1));
        A.omega = v_sub(A.omega, mat3_mul_vec(A.invInertiaWorld, angImp));
        B.omega = v_add(B.omega, mat3_mul_vec(B.invInertiaWorld, angImp));
    }

    // 4. Rows 0..2: 3D ball-and-socket positional constraint
    {
        Vec3 vA = v_add(A.vel, v_cross(A.omega, j.rA));
        Vec3 vB = v_add(B.vel, v_cross(B.omega, j.rB));
        Vec3 cDot = v_add(v_sub(vB, vA), j.biasPos);
        Vec3 imp = mat3_mul_vec(j.kPosInv, v_scale(cDot, -1.0));

        A.vel = v_sub(A.vel, v_scale(imp, A.invMass));
        B.vel = v_add(B.vel, v_scale(imp, B.invMass));
        A.omega = v_sub(A.omega, mat3_mul_vec(A.invInertiaWorld, v_cross(j.rA, imp)));
        B.omega = v_add(B.omega, mat3_mul_vec(B.invInertiaWorld, v_cross(j.rB, imp)));
    }
}
