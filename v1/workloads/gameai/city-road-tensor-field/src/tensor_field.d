module tensor_field;

import math_det;

@nogc nothrow:

// 2x2 symmetric traceless tensor:
//   T = [ a   b ]
//       [ b  -a ]
// Eigenvalues: +r, -r where r = sqrt(a^2 + b^2)
// Major eigenvector: (cos(theta), sin(theta)), theta = 0.5 * atan2(b, a)
// Minor eigenvector: (-sin(theta), cos(theta))
struct Tensor2 {
    double a = 0.0;
    double b = 0.0;
}

Tensor2 tensorFromDir(Vec2 dir) pure @safe {
    Vec2 u = vNorm(dir);
    return Tensor2(u.x * u.x - u.y * u.y, 2.0 * u.x * u.y);
}

Tensor2 tensorFromAngle(double theta) pure @safe {
    double c2 = cosDet(2.0 * theta);
    double s2 = sinDet(2.0 * theta);
    return Tensor2(c2, s2);
}

struct GridBasis {
    double cx = 0.0;
    double cy = 0.0;
    double cos2t = 1.0;
    double sin2t = 0.0;
    double weight = 1.0;
    double invTwoSigmaSq = 0.0;
    bool globalWeight = true;
}

struct RadialBasis {
    double cx = 0.0;
    double cy = 0.0;
    double weight = 1.0;
    double invTwoSigmaSq = 0.0;
    double coreRadiusSq = 100.0;
}

struct RiverChannel {
    bool enabled = false;
    double yBase = 500.0;
    double amp1 = 0.0;
    double freq1 = 0.0;
    double phase1 = 0.0;
    double amp2 = 0.0;
    double freq2 = 0.0;
    double phase2 = 0.0;
    double halfWidth = 22.0;
    double invTwoAlignSigmaSq = 0.0;
    double alignWeight = 0.0;

    int bridgeCount = 0;
    double[6] bridgeX;
    double bridgeHalfWidth = 24.0;
}

struct HillPeak {
    double cx = 0.0;
    double cy = 0.0;
    double height = 0.0;
    double invTwoSigmaSq = 0.0;
}

enum int MAX_GRIDS = 8;
enum int MAX_RADIALS = 6;
enum int MAX_HILLS = 6;

struct TensorField {
    double width = 1000.0;
    double height = 1000.0;
    double margin = 20.0;

    int gridCount = 0;
    GridBasis[MAX_GRIDS] grids;

    int radialCount = 0;
    RadialBasis[MAX_RADIALS] radials;

    RiverChannel river;

    int hillCount = 0;
    HillPeak[MAX_HILLS] hills;
    double contourWeight = 0.0;
}

void initTensorField(ref TensorField f, double width, double height, double margin) pure @safe {
    f.width = width;
    f.height = height;
    f.margin = margin;
    f.gridCount = 0;
    f.radialCount = 0;
    f.river.enabled = false;
    f.river.bridgeCount = 0;
    f.hillCount = 0;
    f.contourWeight = 0.0;
}

void addGridBasis(
    ref TensorField f,
    double cx, double cy, double angle, double weight, double sigma, bool globalWeight
) pure @safe {
    if (f.gridCount >= MAX_GRIDS) return;
    GridBasis g;
    g.cx = cx;
    g.cy = cy;
    g.cos2t = cosDet(2.0 * angle);
    g.sin2t = sinDet(2.0 * angle);
    g.weight = weight;
    g.invTwoSigmaSq = sigma > 1e-6 ? (0.5 / (sigma * sigma)) : 0.0;
    g.globalWeight = globalWeight;
    f.grids[f.gridCount++] = g;
}

void addRadialBasis(
    ref TensorField f,
    double cx, double cy, double weight, double sigma, double coreRadius
) pure @safe {
    if (f.radialCount >= MAX_RADIALS) return;
    RadialBasis r;
    r.cx = cx;
    r.cy = cy;
    r.weight = weight;
    r.invTwoSigmaSq = sigma > 1e-6 ? (0.5 / (sigma * sigma)) : 0.0;
    r.coreRadiusSq = coreRadius * coreRadius;
    f.radials[f.radialCount++] = r;
}

void setRiverChannel(
    ref TensorField f,
    double yBase,
    double amp1, double freq1, double phase1,
    double amp2, double freq2, double phase2,
    double halfWidth, double alignSigma, double alignWeight,
    double bridgeHalfWidth
) pure @safe {
    f.river.enabled = true;
    f.river.yBase = yBase;
    f.river.amp1 = amp1;
    f.river.freq1 = freq1;
    f.river.phase1 = phase1;
    f.river.amp2 = amp2;
    f.river.freq2 = freq2;
    f.river.phase2 = phase2;
    f.river.halfWidth = halfWidth;
    f.river.invTwoAlignSigmaSq = alignSigma > 1e-6 ? (0.5 / (alignSigma * alignSigma)) : 0.0;
    f.river.alignWeight = alignWeight;
    f.river.bridgeCount = 0;
    f.river.bridgeHalfWidth = bridgeHalfWidth;
}

void addRiverBridge(ref TensorField f, double xPos) pure @safe {
    if (f.river.bridgeCount >= 6) return;
    f.river.bridgeX[f.river.bridgeCount++] = xPos;
}

void addHillPeak(ref TensorField f, double cx, double cy, double height, double sigma) pure @safe {
    if (f.hillCount >= MAX_HILLS) return;
    HillPeak h;
    h.cx = cx;
    h.cy = cy;
    h.height = height;
    h.invTwoSigmaSq = sigma > 1e-6 ? (0.5 / (sigma * sigma)) : 0.0;
    f.hills[f.hillCount++] = h;
}

// Evaluate river centerline y(x), slope dy/dx, and signed perpendicular distance.
double riverSignedDist(ref const RiverChannel r, double x, double y, out Vec2 outTangent) pure @safe {
    double arg1 = r.freq1 * x + r.phase1;
    double arg2 = r.freq2 * x + r.phase2;
    double yr = r.yBase + r.amp1 * sinDet(arg1) + r.amp2 * sinDet(arg2);
    double slope = r.amp1 * r.freq1 * cosDet(arg1) + r.amp2 * r.freq2 * cosDet(arg2);
    double invNorm = 1.0 / sqrtDet(1.0 + slope * slope);
    outTangent = Vec2(invNorm, slope * invNorm);
    return (y - yr) * invNorm;
}

bool isInRiver(ref const TensorField f, double x, double y) pure @safe {
    if (!f.river.enabled) return false;
    Vec2 tang;
    double d = riverSignedDist(f.river, x, y, tang);
    return fabsDet(d) < f.river.halfWidth;
}

bool isInRiverExpanded(ref const TensorField f, double x, double y, double extraPad) pure @safe {
    if (!f.river.enabled) return false;
    Vec2 tang;
    double d = riverSignedDist(f.river, x, y, tang);
    return fabsDet(d) < (f.river.halfWidth + extraPad);
}

bool isBridgeCorridor(ref const TensorField f, double x) pure @safe {
    if (!f.river.enabled) return false;
    for (int i = 0; i < f.river.bridgeCount; i++) {
        if (fabsDet(x - f.river.bridgeX[i]) <= f.river.bridgeHalfWidth) {
            return true;
        }
    }
    return false;
}

bool isInsideDomain(ref const TensorField f, double x, double y) pure @safe {
    return x >= f.margin && x <= (f.width - f.margin)
        && y >= f.margin && y <= (f.height - f.margin);
}

// Evaluate terrain elevation and analytical gradient.
double sampleElevation(ref const TensorField f, double x, double y, out Vec2 outGrad) pure @safe {
    double elev = 0.0;
    double gx = 0.0;
    double gy = 0.0;
    for (int i = 0; i < f.hillCount; i++) {
        auto h = f.hills[i];
        double dx = x - h.cx;
        double dy = y - h.cy;
        double r2 = dx * dx + dy * dy;
        double e = h.height * expDet(-r2 * h.invTwoSigmaSq);
        elev += e;
        double factor = -2.0 * h.invTwoSigmaSq * e;
        gx += factor * dx;
        gy += factor * dy;
    }
    outGrad = Vec2(gx, gy);
    return elev;
}

// Smooth weighted superposition of all basis tensor fields at (x, y).
Tensor2 sampleTensor(ref const TensorField f, double x, double y) pure @safe {
    double a = 0.0;
    double b = 0.0;

    // 1. Grid basis fields
    for (int i = 0; i < f.gridCount; i++) {
        auto g = f.grids[i];
        double w = g.weight;
        if (!g.globalWeight) {
            double dx = x - g.cx;
            double dy = y - g.cy;
            w *= expDet(-(dx * dx + dy * dy) * g.invTwoSigmaSq);
        }
        a += w * g.cos2t;
        b += w * g.sin2t;
    }

    // 2. Radial basis fields (downtown plazas / historic roundabouts)
    for (int i = 0; i < f.radialCount; i++) {
        auto r = f.radials[i];
        double dx = x - r.cx;
        double dy = y - r.cy;
        double r2 = dx * dx + dy * dy;
        if (r2 > 1e-12) {
            double decay = expDet(-r2 * r.invTwoSigmaSq);
            double coreAtten = r2 / (r2 + r.coreRadiusSq);
            double invR2 = 1.0 / r2;
            double w = r.weight * decay * coreAtten;
            a += w * ((dx * dx - dy * dy) * invR2);
            b += w * ((2.0 * dx * dy) * invR2);
        }
    }

    // 3. Riverfront alignment corridor
    if (f.river.enabled && f.river.alignWeight > 0.0) {
        Vec2 tang;
        double dist = riverSignedDist(f.river, x, y, tang);
        double w = f.river.alignWeight * expDet(-(dist * dist) * f.river.invTwoAlignSigmaSq);
        a += w * (tang.x * tang.x - tang.y * tang.y);
        b += w * (2.0 * tang.x * tang.y);
    }

    // 4. Terrain heightfield contour steering
    if (f.hillCount > 0 && f.contourWeight > 0.0) {
        Vec2 grad;
        sampleElevation(f, x, y, grad);
        double g2 = grad.x * grad.x + grad.y * grad.y;
        if (g2 > 1e-10) {
            // Contour tangent is perpendicular to gradient: (-gy, gx)
            double invG2 = 1.0 / g2;
            double slopeMag = sqrtDet(g2);
            double w = f.contourWeight * clampDet(slopeMag * 2.5, 0.0, 1.5);
            double tx = -grad.y;
            double ty = grad.x;
            a += w * ((tx * tx - ty * ty) * invG2);
            b += w * ((2.0 * tx * ty) * invG2);
        }
    }

    return Tensor2(a, b);
}

// Analytical eigenvector extraction from symmetric traceless tensor.
bool extractEigenDir(Tensor2 t, bool isMajor, out Vec2 outDir) pure @safe {
    double magSq = t.a * t.a + t.b * t.b;
    if (magSq < 1e-14) {
        outDir = isMajor ? Vec2(1.0, 0.0) : Vec2(0.0, 1.0);
        return false;
    }
    double theta = 0.5 * atan2Det(t.b, t.a);
    double c = cosDet(theta);
    double s = sinDet(theta);
    if (isMajor) {
        outDir = Vec2(c, s);
    } else {
        outDir = Vec2(-s, c);
    }
    return true;
}

// Sign-consistent eigenvector sampling along a streamline tangent prevDir.
bool sampleEigenDirAligned(
    ref const TensorField f, double x, double y,
    bool isMajor, Vec2 prevDir, out Vec2 outDir
) pure @safe {
    Tensor2 t = sampleTensor(f, x, y);
    if (!extractEigenDir(t, isMajor, outDir)) {
        outDir = prevDir;
        return false;
    }
    if (vDot(outDir, prevDir) < 0.0) {
        outDir.x = -outDir.x;
        outDir.y = -outDir.y;
    }
    return true;
}

// Urban zoning density in [0, 1]: highest near radial downtown cores & city center.
double zoningDensity(ref const TensorField f, double x, double y) pure @safe {
    double best = 0.0;
    for (int i = 0; i < f.radialCount; i++) {
        auto r = f.radials[i];
        double dx = x - r.cx;
        double dy = y - r.cy;
        double d2 = dx * dx + dy * dy;
        double val = expDet(-d2 * (r.invTwoSigmaSq * 0.75));
        if (val > best) best = val;
    }
    // Gentle center falloff floor so midtown remains moderately dense
    double cx = x - 0.5 * f.width;
    double cy = y - 0.5 * f.height;
    double centerVal = 0.45 * expDet(-(cx * cx + cy * cy) / (2.0 * 320.0 * 320.0));
    return clampDet(maxDet(best, centerVal), 0.0, 1.0);
}
