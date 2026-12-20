module sonar_fusion;

import sonar_math;

extern(C) @nogc nothrow:

enum uint GRID_W = 96;
enum uint GRID_H = 96;
enum uint GRID_CELLS = GRID_W * GRID_H;
enum float CELL_RES = 0.12f; // 12 cm/cell -> 11.52 m x 11.52 m

enum uint NUM_SONARS = 8;
enum float BEAM_HALF_ANGLE = 0.26179939f; // 15 deg half-angle (30 deg cone)
enum float RADIAL_WIDTH = 0.18f;        // +-18 cm shell thickness
enum float MAX_SONAR_RANGE = 4.5f;
enum float MIN_SONAR_RANGE = 0.18f;

struct SonarGrid {
    float[GRID_CELLS] prob;
    uint[GRID_CELLS] updates;
    uint beamsFused;
    uint echoesRejected;
}

struct CrosstalkGate {
    float[NUM_SONARS][3] history;
    uint[NUM_SONARS] counts;
}

void initGrid(ref SonarGrid g) {
    for (uint i = 0; i < GRID_CELLS; i++) {
        g.prob[i] = 0.5f;
        g.updates[i] = 0;
    }
    g.beamsFused = 0;
    g.echoesRejected = 0;
}

void initGate(ref CrosstalkGate gate) {
    for (uint s = 0; s < NUM_SONARS; s++) {
        gate.counts[s] = 0;
        for (uint k = 0; k < 3; k++) {
            gate.history[k][s] = MAX_SONAR_RANGE;
        }
    }
}

private float median3(float a, float b, float c) {
    if (a > b) { float t = a; a = b; b = t; }
    if (b > c) { float t = b; b = c; c = t; }
    if (a > b) { float t = a; a = b; b = t; }
    return b;
}

/// Evaluates wide-beam polar cone Bayes inverse sensor model P(occ | r, alpha, R).
float polarConeSensorProb(float r, float alphaAbs, float measuredR, bool hasHit) {
    if (alphaAbs > BEAM_HALF_ANGLE) return 0.5f;
    float angRatio = alphaAbs / BEAM_HALF_ANGLE;
    float wTheta = 1.0f - angRatio * angRatio;

    if (r < measuredR - RADIAL_WIDTH) {
        // Region I: empty cone interior before return arc
        float rNorm = r / (measuredR > 0.2f ? measuredR : 0.2f);
        float wR = 1.0f - rNorm * rNorm;
        if (wR < 0.0f) wR = 0.0f;
        float pEmpty = 0.5f - 0.34f * wTheta * wR;
        return s_clampf(pEmpty, 0.08f, 0.5f);
    }

    if (hasHit && s_fabsf(r - measuredR) <= RADIAL_WIDTH) {
        // Region II: uncertain occupied arc shell at radius R +- RADIAL_WIDTH
        float drNorm = (r - measuredR) / RADIAL_WIDTH;
        float wR = 1.0f - drNorm * drNorm;
        if (wR < 0.0f) wR = 0.0f;
        float pOcc = 0.5f + 0.38f * wTheta * wR;
        return s_clampf(pOcc, 0.5f, 0.92f);
    }

    return 0.5f;
}

private float bayesFuse(float prior, float pSensor) {
    if (pSensor == 0.5f) return prior;
    double num = cast(double)pSensor * cast(double)prior;
    double den = num + (1.0 - cast(double)pSensor) * (1.0 - cast(double)prior);
    if (den < 1e-12) return prior;
    return s_clampf(cast(float)(num / den), 0.01f, 0.99f);
}

/// Filters an 8-transducer ultrasonic scan ring for multi-sensor acoustic crosstalk and multipath spikes.
void filterCrosstalkRing(
    ref CrosstalkGate gate,
    const ref float[NUM_SONARS] rawRanges,
    ref float[NUM_SONARS] outClean,
    ref bool[NUM_SONARS] outValid,
    ref uint rejectedOut
) {
    for (uint s = 0; s < NUM_SONARS; s++) {
        float raw = rawRanges[s];
        uint slot = gate.counts[s] % 3;
        gate.history[slot][s] = raw;
        gate.counts[s] += 1;

        if (raw < MIN_SONAR_RANGE || raw > MAX_SONAR_RANGE + 0.5f) {
            outClean[s] = MAX_SONAR_RANGE;
            outValid[s] = false;
            rejectedOut += 1;
            continue;
        }

        // 1. Temporal jump & median-of-3 consistency check
        float med = (gate.counts[s] >= 3)
            ? median3(gate.history[0][s], gate.history[1][s], gate.history[2][s])
            : raw;
        if (gate.counts[s] >= 3 && s_fabsf(raw - med) > 1.15f) {
            outClean[s] = med;
            outValid[s] = false;
            rejectedOut += 1;
            continue;
        }

        // 2. Inter-transducer crosstalk gate: a sudden isolated short reading matching an adjacent
        //    transducer's echo time within 6 cm while opposite neighbor sees open space indicates acoustic crosstalk.
        uint prevS = (s + NUM_SONARS - 1) % NUM_SONARS;
        uint nextS = (s + 1) % NUM_SONARS;
        bool crosstalkSuspicion = false;
        if (raw < 1.35f) {
            bool matchesNeighbor = (s_fabsf(raw - rawRanges[prevS]) < 0.055f) ||
                                   (s_fabsf(raw - rawRanges[nextS]) < 0.055f);
            bool neighborMuchFurther = (rawRanges[prevS] > raw + 1.6f) || (rawRanges[nextS] > raw + 1.6f);
            if (matchesNeighbor && neighborMuchFurther && s_fabsf(raw - med) > 0.45f) {
                crosstalkSuspicion = true;
            }
        }

        if (crosstalkSuspicion) {
            outClean[s] = med;
            outValid[s] = false;
            rejectedOut += 1;
        } else {
            outClean[s] = raw;
            outValid[s] = true;
        }
    }
}

void fuseSonarCone(
    ref SonarGrid g,
    double sx,
    double sy,
    double beamAngle,
    float measuredR
) {
    bool hasHit = measuredR < (MAX_SONAR_RANGE - 0.05f);
    float effR = hasHit ? measuredR : MAX_SONAR_RANGE;
    double rBound = cast(double)(effR + RADIAL_WIDTH + CELL_RES);

    int minX = cast(int)((sx - rBound) / CELL_RES);
    int maxX = cast(int)((sx + rBound) / CELL_RES);
    int minY = cast(int)((sy - rBound) / CELL_RES);
    int maxY = cast(int)((sy + rBound) / CELL_RES);

    if (minX < 0) minX = 0;
    if (minY < 0) minY = 0;
    if (maxX >= cast(int)GRID_W) maxX = cast(int)GRID_W - 1;
    if (maxY >= cast(int)GRID_H) maxY = cast(int)GRID_H - 1;

    for (int gy = minY; gy <= maxY; gy++) {
        double cy = (cast(double)gy + 0.5) * CELL_RES;
        double dy = cy - sy;
        for (int gx = minX; gx <= maxX; gx++) {
            double cx = (cast(double)gx + 0.5) * CELL_RES;
            double dx = cx - sx;
            double dist = s_sqrt(dx * dx + dy * dy);
            if (dist < 0.08 || dist > rBound) continue;

            double cellAngle = s_atan2(dy, dx);
            double alpha = s_fabs(s_wrap_angle(cellAngle - beamAngle));
            if (alpha > cast(double)BEAM_HALF_ANGLE) continue;

            float pSens = polarConeSensorProb(cast(float)dist, cast(float)alpha, effR, hasHit);
            if (pSens != 0.5f) {
                uint idx = cast(uint)gy * GRID_W + cast(uint)gx;
                g.prob[idx] = bayesFuse(g.prob[idx], pSens);
                g.updates[idx] += 1;
            }
        }
    }
    g.beamsFused += 1;
}
