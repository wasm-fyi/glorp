module dwa;

import core.simd;
import math_simd;
import costmap;

@nogc nothrow:

struct RobotState {
    float x;
    float y;
    float theta;
    float v;
    float w;
}

struct DWAParams {
    float vMin = 0.0f;
    float vMax = 1.65f;
    float wMax = 1.80f;
    float accV = 1.40f;
    float accW = 2.80f;
    float dtCtrl = 0.10f;
    float dtSim = 0.08f;
    int simSteps = 22; // 1.76 s horizon
    int vSamples = 12;
    int wSamples = 21;
    float weightHeading = 0.42f;
    float weightClearance = 0.36f;
    float weightVelocity = 0.22f;
}

struct DWACommand {
    float v;
    float w;
    float bestScore;
    float minClearance;
    int admissibleCount;
}

struct TrajEval {
    float v;
    float w;
    float headingScore;
    float clearanceScore;
    float velocityScore;
    float minClear;
    bool admissible;
}

/// Evaluates up to 4 candidate (v, w) arcs concurrently using SIMD128 state vectors.
void evaluateBatch4(
    const(HallWorld)* world,
    const(RobotState)* state,
    const(DWAParams)* params,
    float goalX,
    float goalY,
    float4 vCand,
    float4 wCand,
    TrajEval[4]* outEvals
) {
    float4 x = splat4(state.x);
    float4 y = splat4(state.y);
    float4 th = splat4(state.theta);
    float4 minClear = splat4(4.0f);
    float4 dt = splat4(params.dtSim);

    for (int step = 1; step <= params.simSteps; ++step) {
        th += wCand * dt;
        float4 c = cos4(th);
        float4 s = sin4(th);
        x += vCand * c * dt;
        y += vCand * s * dt;

        float4 stepClear = evalClearance4(world, x, y, cast(float)step * params.dtSim);
        minClear = min4(minClear, stepClear);
    }

    foreach (lane; 0 .. 4) {
        float clear = minClear[lane];
        float v = vCand[lane];
        // Dynamic window braking admissibility check: v^2 <= 2 * accV * clear
        float stopDist = (v * v) / (2.0f * params.accV);
        bool ok = (clear > 0.04f) && (stopDist < clear);

        float endX = x[lane];
        float endY = y[lane];
        float endTh = th[lane];
        float goalAng = atan2Approx(goalY - endY, goalX - endX);
        float err = fabsf_hw(wrapAngle(goalAng - endTh));
        float headScore = (PI - err) / PI;

        float clearCap = clear > 1.8f ? 1.8f : clear;
        float clearScore = clearCap / 1.8f;
        float velScore = v / params.vMax;

        (*outEvals)[lane].v = v;
        (*outEvals)[lane].w = wCand[lane];
        (*outEvals)[lane].headingScore = headScore;
        (*outEvals)[lane].clearanceScore = clearScore;
        (*outEvals)[lane].velocityScore = velScore;
        (*outEvals)[lane].minClear = clear;
        (*outEvals)[lane].admissible = ok;
    }
}

DWACommand selectVelocityCommand(
    const(HallWorld)* world,
    const(RobotState)* state,
    const(DWAParams)* params,
    float goalX,
    float goalY
) {
    // Compute Dynamic Window V_d = V_s intersect V_a
    float vLo = state.v - params.accV * params.dtCtrl;
    float vHi = state.v + params.accV * params.dtCtrl;
    if (vLo < params.vMin) vLo = params.vMin;
    if (vHi > params.vMax) vHi = params.vMax;

    float wLo = state.w - params.accW * params.dtCtrl;
    float wHi = state.w + params.accW * params.dtCtrl;
    if (wLo < -params.wMax) wLo = -params.wMax;
    if (wHi > params.wMax) wHi = params.wMax;

    int total = params.vSamples * params.wSamples;
    float[256] candV = void;
    float[256] candW = void;
    int count = 0;

    float dv = (params.vSamples > 1) ? (vHi - vLo) / cast(float)(params.vSamples - 1) : 0.0f;
    float dw = (params.wSamples > 1) ? (wHi - wLo) / cast(float)(params.wSamples - 1) : 0.0f;

    for (int iv = 0; iv < params.vSamples; ++iv) {
        float vv = vLo + dv * cast(float)iv;
        for (int iw = 0; iw < params.wSamples; ++iw) {
            if (count >= 256) break;
            candV[count] = vv;
            candW[count] = wLo + dw * cast(float)iw;
            ++count;
        }
    }

    DWACommand best;
    best.v = 0.0f;
    best.w = 0.0f;
    best.bestScore = -1.0f;
    best.minClearance = 0.0f;
    best.admissibleCount = 0;

    // Pad tail to multiple of 4
    while ((count & 3) != 0 && count < 256) {
        candV[count] = 0.0f;
        candW[count] = 0.0f;
        ++count;
    }

    for (int idx = 0; idx < count; idx += 4) {
        float4 vVec = void;
        float4 wVec = void;
        foreach (k; 0 .. 4) {
            vVec[k] = candV[idx + k];
            wVec[k] = candW[idx + k];
        }
        TrajEval[4] evals = void;
        evaluateBatch4(world, state, params, goalX, goalY, vVec, wVec, &evals);

        int validLanes = (idx + 4 <= total) ? 4 : (total - idx);
        for (int lane = 0; lane < validLanes; ++lane) {
            if (!evals[lane].admissible) continue;
            best.admissibleCount += 1;
            float totalScore = params.weightHeading * evals[lane].headingScore
                             + params.weightClearance * evals[lane].clearanceScore
                             + params.weightVelocity * evals[lane].velocityScore;
            if (totalScore > best.bestScore) {
                best.bestScore = totalScore;
                best.v = evals[lane].v;
                best.w = evals[lane].w;
                best.minClearance = evals[lane].minClear;
            }
        }
    }

    // Emergency rotation recovery if zero admissible arcs
    if (best.admissibleCount == 0) {
        best.v = 0.0f;
        best.w = (state.w >= 0.0f) ? 0.9f : -0.9f;
    }
    return best;
}
