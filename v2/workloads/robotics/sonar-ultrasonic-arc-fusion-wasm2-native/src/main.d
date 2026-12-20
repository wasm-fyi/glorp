module main;

import sonar_math;
import sonar_fusion;

extern(C) @nogc nothrow:

private __gshared SonarGrid gGrid;
private __gshared CrosstalkGate gGate;

private ulong fnv1a64(ulong h, ulong x) {
    h ^= x;
    h *= 0x100000001b3UL;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdUL;
    h ^= h >> 33;
    return h;
}

private ulong quantizeF32(float x) {
    float c = s_clampf(x, -10.0f, 10.0f);
    return cast(ulong)cast(long)(c * 1048576.0f);
}

struct Wall { double x1, y1, x2, y2; }
struct Obstacle { double cx, cy, r; }

private enum uint NUM_WALLS = 6;
private enum uint NUM_OBS = 3;
private enum uint NUM_POSES = 36;

private double rayWall(double ox, double oy, double dx, double dy, Wall w) {
    double vx = w.x2 - w.x1;
    double vy = w.y2 - w.y1;
    double denom = dx * vy - dy * vx;
    if (s_fabs(denom) < 1e-9) return MAX_SONAR_RANGE + 1.0;
    double qx = w.x1 - ox;
    double qy = w.y1 - oy;
    double t = (qx * vy - qy * vx) / denom;
    double u = (qx * dy - qy * dx) / denom;
    if (t > 0.05 && u >= 0.0 && u <= 1.0) return t;
    return MAX_SONAR_RANGE + 1.0;
}

private double rayCircle(double ox, double oy, double dx, double dy, Obstacle o) {
    double fx = ox - o.cx;
    double fy = oy - o.cy;
    double b = 2.0 * (fx * dx + fy * dy);
    double c = fx * fx + fy * fy - o.r * o.r;
    double disc = b * b - 4.0 * c;
    if (disc < 0.0) return MAX_SONAR_RANGE + 1.0;
    double sq = s_sqrt(disc);
    double t1 = (-b - sq) * 0.5;
    if (t1 > 0.05) return t1;
    double t2 = (-b + sq) * 0.5;
    if (t2 > 0.05) return t2;
    return MAX_SONAR_RANGE + 1.0;
}

private bool verifyBayesConeAndGate() {
    // Empty interior must reduce occupancy probability; return arc must increase it
    float pEmpty = polarConeSensorProb(1.0f, 0.0f, 2.5f, true);
    float pArc = polarConeSensorProb(2.5f, 0.0f, 2.5f, true);
    float pEdge = polarConeSensorProb(2.5f, BEAM_HALF_ANGLE * 0.9f, 2.5f, true);
    if (pEmpty >= 0.45f || pArc <= 0.80f || pEdge >= pArc) return false;
    return true;
}

ulong benchmark() {
    if (!verifyBayesConeAndGate()) {
        return 0xDEAD000500000001UL;
    }

    initGrid(gGrid);
    initGate(gGate);

    const Wall[NUM_WALLS] walls = [
        Wall(0.6, 0.6, 10.9, 0.6),
        Wall(10.9, 0.6, 10.9, 10.9),
        Wall(10.9, 10.9, 0.6, 10.9),
        Wall(0.6, 10.9, 0.6, 0.6),
        Wall(0.6, 5.4, 4.8, 5.4),
        Wall(6.8, 4.2, 6.8, 8.8)
    ];
    const Obstacle[NUM_OBS] obs = [
        Obstacle(3.2, 2.8, 0.55),
        Obstacle(8.4, 3.0, 0.60),
        Obstacle(4.2, 8.4, 0.50)
    ];

    ulong rng = 0x9E3779B97F4A7C15UL;

    for (uint p = 0; p < NUM_POSES; p++) {
        double u = cast(double)p / cast(double)(NUM_POSES - 1);
        double rx = 2.0 + u * 6.8;
        double ry = 5.6 + 2.4 * s_sin(u * TWO_PI);
        double rTheta = 0.4 * s_cos(u * PI);

        float[NUM_SONARS] rawRanges;
        for (uint s = 0; s < NUM_SONARS; s++) {
            double centerAng = rTheta + cast(double)s * (TWO_PI / cast(double)NUM_SONARS);
            // Wide ultrasonic cone picks shortest specular/diffusive return across 5 sub-rays
            double best = MAX_SONAR_RANGE;
            for (int sub = -2; sub <= 2; sub++) {
                double a = centerAng + cast(double)sub * (cast(double)BEAM_HALF_ANGLE * 0.45);
                double dx = s_cos(a);
                double dy = s_sin(a);
                for (uint w = 0; w < NUM_WALLS; w++) {
                    double t = rayWall(rx, ry, dx, dy, walls[w]);
                    if (t < best) best = t;
                }
                for (uint o = 0; o < NUM_OBS; o++) {
                    double t = rayCircle(rx, ry, dx, dy, obs[o]);
                    if (t < best) best = t;
                }
            }
            rng ^= rng << 13;
            rng ^= rng >> 7;
            rng ^= rng << 17;
            float noise = (cast(float)(rng & 0x3FF) / 1024.0f - 0.5f) * 0.04f;
            float rMeas = cast(float)best + noise;

            // Inject deterministic acoustic crosstalk spikes on specific pose/transducer slots
            if ((p % 5 == 2) && (s == 3)) {
                rMeas = 0.62f;
            } else if ((p % 7 == 4) && (s == 6)) {
                rMeas = 0.48f;
            }
            rawRanges[s] = rMeas;
        }

        float[NUM_SONARS] cleanRanges;
        bool[NUM_SONARS] validMask;
        filterCrosstalkRing(gGate, rawRanges, cleanRanges, validMask, gGrid.echoesRejected);

        for (uint s = 0; s < NUM_SONARS; s++) {
            if (!validMask[s]) continue;
            double beamAng = rTheta + cast(double)s * (TWO_PI / cast(double)NUM_SONARS);
            fuseSonarCone(gGrid, rx, ry, beamAng, cleanRanges[s]);
        }
    }

    if (gGrid.echoesRejected == 0 || gGrid.beamsFused < 180) {
        return 0xDEAD000500000002UL;
    }

    ulong h = 0xcbf29ce484222325UL;
    h = fnv1a64(h, gGrid.beamsFused);
    h = fnv1a64(h, gGrid.echoesRejected);

    uint occCount = 0;
    uint freeCount = 0;
    for (uint i = 0; i < GRID_CELLS; i++) {
        float pVal = gGrid.prob[i];
        if (pVal > 0.65f) occCount += 1;
        else if (pVal < 0.35f) freeCount += 1;
        if ((i & 3) == 0) {
            h = fnv1a64(h, quantizeF32(pVal));
        }
    }
    h = fnv1a64(h, occCount);
    h = fnv1a64(h, freeCount);
    return h;
}
