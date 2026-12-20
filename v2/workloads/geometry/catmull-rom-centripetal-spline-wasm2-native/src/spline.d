module spline;

import ldc.intrinsics : llvm_sqrt;

extern(C) @nogc nothrow:

pure double dabs(double x) {
    return x < 0.0 ? -x : x;
}

pure double dsqrt(double x) {
    return llvm_sqrt(x);
}

struct Vec3 {
    double x;
    double y;
    double z;

@nogc nothrow pure:
    Vec3 opBinary(string op)(Vec3 rhs) const {
        static if (op == "+") {
            return Vec3(x + rhs.x, y + rhs.y, z + rhs.z);
        } else static if (op == "-") {
            return Vec3(x - rhs.x, y - rhs.y, z - rhs.z);
        } else {
            static assert(false);
        }
    }

    Vec3 scale(double s) const {
        return Vec3(x * s, y * s, z * s);
    }

    double dot(Vec3 rhs) const {
        return x * rhs.x + y * rhs.y + z * rhs.z;
    }

    Vec3 cross(Vec3 rhs) const {
        return Vec3(
            y * rhs.z - z * rhs.y,
            z * rhs.x - x * rhs.z,
            x * rhs.y - y * rhs.x
        );
    }

    double normSq() const {
        return x * x + y * y + z * z;
    }

    double norm() const {
        return dsqrt(normSq());
    }
}

enum uint MAX_CTRL = 128;
enum uint MAX_ARC_SAMPLES = 2048;

enum AlphaMode : ubyte {
    Uniform = 0,
    Centripetal = 1,
    Chordal = 2
}

struct SplineEval {
    Vec3 pos;
    Vec3 vel;
    Vec3 acc;
    double curvature;
}

struct SplineRing {
    Vec3[MAX_CTRL] pts;
    double[MAX_CTRL + 4] knots;
    uint count;
    bool closed;
    AlphaMode mode;
}

pure double knotDelta(Vec3 a, Vec3 b, AlphaMode mode) {
    if (mode == AlphaMode.Uniform) {
        return 1.0;
    }
    double d2 = (b - a).normSq();
    if (d2 < 1e-24) {
        return 1e-6;
    }
    if (mode == AlphaMode.Centripetal) {
        // ||b - a||^0.5 = (||b - a||^2)^0.25
        return dsqrt(dsqrt(d2));
    }
    return dsqrt(d2);
}

void spline_init(SplineRing* ring, const Vec3* ctrl, uint n, bool closed, AlphaMode mode) {
    if (n > MAX_CTRL) n = MAX_CTRL;
    ring.count = n;
    ring.closed = closed;
    ring.mode = mode;
    for (uint i = 0; i < n; ++i) {
        ring.pts[i] = ctrl[i];
    }

    // Parameterize cumulative knot vector over segments
    ring.knots[0] = 0.0;
    if (closed) {
        for (uint i = 0; i < n; ++i) {
            Vec3 p0 = ring.pts[i];
            Vec3 p1 = ring.pts[(i + 1) % n];
            ring.knots[i + 1] = ring.knots[i] + knotDelta(p0, p1, mode);
        }
    } else {
        for (uint i = 0; i + 1 < n; ++i) {
            ring.knots[i + 1] = ring.knots[i] + knotDelta(ring.pts[i], ring.pts[i + 1], mode);
        }
    }
}

private pure void segmentQuad(
    const SplineRing* ring,
    uint seg,
    out Vec3 p0, out Vec3 p1, out Vec3 p2, out Vec3 p3,
    out double t0, out double t1, out double t2, out double t3
) {
    uint n = ring.count;
    if (ring.closed) {
        uint i0 = (seg + n - 1) % n;
        uint i1 = seg % n;
        uint i2 = (seg + 1) % n;
        uint i3 = (seg + 2) % n;
        p0 = ring.pts[i0];
        p1 = ring.pts[i1];
        p2 = ring.pts[i2];
        p3 = ring.pts[i3];

        double d01 = knotDelta(p0, p1, ring.mode);
        double d12 = knotDelta(p1, p2, ring.mode);
        double d23 = knotDelta(p2, p3, ring.mode);
        t1 = ring.knots[seg];
        t0 = t1 - d01;
        t2 = t1 + d12;
        t3 = t2 + d23;
    } else {
        // Open curve with phantom extrapolated endpoints
        p1 = ring.pts[seg];
        p2 = ring.pts[seg + 1];
        p0 = (seg == 0) ? (p1 + (p1 - p2)) : ring.pts[seg - 1];
        p3 = (seg + 2 >= n) ? (p2 + (p2 - p1)) : ring.pts[seg + 2];

        t1 = ring.knots[seg];
        t2 = ring.knots[seg + 1];
        t0 = t1 - knotDelta(p0, p1, ring.mode);
        t3 = t2 + knotDelta(p2, p3, ring.mode);
    }
}

pure SplineEval evalBarryGoldman(const SplineRing* ring, uint seg, double u) {
    Vec3 p0, p1, p2, p3;
    double t0, t1, t2, t3;
    segmentQuad(ring, seg, p0, p1, p2, p3, t0, t1, t2, t3);

    double t = t1 + u * (t2 - t1);

    double inv01 = 1.0 / (t1 - t0);
    double inv12 = 1.0 / (t2 - t1);
    double inv23 = 1.0 / (t3 - t2);
    double inv02 = 1.0 / (t2 - t0);
    double inv13 = 1.0 / (t3 - t1);

    // Level 1 linear interpolants and exact t-derivatives
    Vec3 a1 = p0.scale((t1 - t) * inv01) + p1.scale((t - t0) * inv01);
    Vec3 a2 = p1.scale((t2 - t) * inv12) + p2.scale((t - t1) * inv12);
    Vec3 a3 = p2.scale((t3 - t) * inv23) + p3.scale((t - t2) * inv23);

    Vec3 da1 = (p1 - p0).scale(inv01);
    Vec3 da2 = (p2 - p1).scale(inv12);
    Vec3 da3 = (p3 - p2).scale(inv23);

    // Level 2 quadratic blends + 1st & 2nd derivatives
    Vec3 b1 = a1.scale((t2 - t) * inv02) + a2.scale((t - t0) * inv02);
    Vec3 b2 = a2.scale((t3 - t) * inv13) + a3.scale((t - t1) * inv13);

    Vec3 db1 = (a2 - a1).scale(inv02) + da1.scale((t2 - t) * inv02) + da2.scale((t - t0) * inv02);
    Vec3 db2 = (a3 - a2).scale(inv13) + da2.scale((t3 - t) * inv13) + da3.scale((t - t1) * inv13);

    Vec3 ddb1 = (da2 - da1).scale(2.0 * inv02);
    Vec3 ddb2 = (da3 - da2).scale(2.0 * inv13);

    // Level 3 cubic blend + 1st & 2nd derivatives w.r.t. t
    Vec3 c = b1.scale((t2 - t) * inv12) + b2.scale((t - t1) * inv12);
    Vec3 dc = (b2 - b1).scale(inv12) + db1.scale((t2 - t) * inv12) + db2.scale((t - t1) * inv12);
    Vec3 ddc = (db2 - db1).scale(2.0 * inv12) + ddb1.scale((t2 - t) * inv12) + ddb2.scale((t - t1) * inv12);

    double speed = dc.norm();
    double kappa = 0.0;
    if (speed > 1e-12) {
        Vec3 cr = dc.cross(ddc);
        kappa = cr.norm() / (speed * speed * speed);
    }

    SplineEval res;
    res.pos = c;
    res.vel = dc;
    res.acc = ddc;
    res.curvature = kappa;
    return res;
}

double computeArcLengthTable(const SplineRing* ring, uint subStepsPerSeg, double* cumArc, uint* outCount) {
    // 5-point Gauss-Legendre quadrature on [0, 1]
    static immutable double[5] glX = [
        0.04691007703066802,
        0.23076534494715845,
        0.50000000000000000,
        0.76923465505284155,
        0.95308992296933198
    ];
    static immutable double[5] glW = [
        0.11846344252809454,
        0.23931433524968324,
        0.28444444444444444,
        0.23931433524968324,
        0.11846344252809454
    ];

    uint nSeg = ring.closed ? ring.count : (ring.count - 1);
    uint idx = 0;
    double total = 0.0;
    cumArc[0] = 0.0;

    for (uint s = 0; s < nSeg; ++s) {
        double dtSeg = ring.knots[s + 1] - ring.knots[s];
        double du = 1.0 / cast(double)subStepsPerSeg;
        for (uint k = 0; k < subStepsPerSeg; ++k) {
            double u0 = cast(double)k * du;
            double segLen = 0.0;
            for (uint q = 0; q < 5; ++q) {
                double uq = u0 + du * glX[q];
                SplineEval ev = evalBarryGoldman(ring, s, uq);
                segLen += glW[q] * ev.vel.norm();
            }
            total += segLen * du * dtSeg;
            idx++;
            if (idx < MAX_ARC_SAMPLES) {
                cumArc[idx] = total;
            }
        }
    }
    *outCount = idx + 1;
    return total;
}

SplineEval sampleAtArcLength(const SplineRing* ring, uint subStepsPerSeg, const double* cumArc, uint arcCount, double targetS) {
    uint nSeg = ring.closed ? ring.count : (ring.count - 1);
    if (targetS <= 0.0) {
        return evalBarryGoldman(ring, 0, 0.0);
    }
    double total = cumArc[arcCount - 1];
    if (targetS >= total) {
        return evalBarryGoldman(ring, nSeg - 1, 1.0);
    }

    uint lo = 0;
    uint hi = arcCount - 1;
    while (lo + 1 < hi) {
        uint mid = (lo + hi) >> 1;
        if (cumArc[mid] <= targetS) lo = mid;
        else hi = mid;
    }

    double s0 = cumArc[lo];
    double s1 = cumArc[lo + 1];
    double frac = (s1 > s0) ? (targetS - s0) / (s1 - s0) : 0.0;

    uint seg = lo / subStepsPerSeg;
    uint sub = lo % subStepsPerSeg;
    double u = (cast(double)sub + frac) / cast(double)subStepsPerSeg;
    return evalBarryGoldman(ring, seg, u);
}
