module rk4;

@nogc nothrow:

struct Params {
    double sigma;
    double rho;
    double beta;
    double mu;
    double kappa1;
    double kappa2;
}

struct State6 {
    double[6] v; // x, y, z (Lorenz), u, v (Van der Pol), e (energy integral)
}

enum uint MAX_TRAJ = 4096;

__gshared State6[MAX_TRAJ] gTraj;

private double absd(double x) {
    return x < 0.0 ? -x : x;
}

private void evalRhs(const ref State6 s, const ref Params p, ref State6 k) {
    double x = s.v[0];
    double y = s.v[1];
    double z = s.v[2];
    double u = s.v[3];
    double w = s.v[4];

    // Smooth bounded coupling from Lorenz x into Van der Pol forcing
    double xScaled = x * 0.05;
    double drive = xScaled / (1.0 + absd(xScaled));

    k.v[0] = p.sigma * (y - x) + p.kappa1 * u;
    k.v[1] = x * (p.rho - z) - y;
    k.v[2] = x * y - p.beta * z;
    k.v[3] = w;
    k.v[4] = p.mu * (1.0 - u * u) * w - u + p.kappa2 * drive;
    k.v[5] = 0.01 * (x * x + y * y + z * z + u * u + w * w);
}

void rk4Step(ref State6 s, const ref Params p, double dt) {
    State6 k1, k2, k3, k4, tmp;
    double halfDt = 0.5 * dt;

    evalRhs(s, p, k1);
    for (int i = 0; i < 6; i++) {
        tmp.v[i] = s.v[i] + halfDt * k1.v[i];
    }

    evalRhs(tmp, p, k2);
    for (int i = 0; i < 6; i++) {
        tmp.v[i] = s.v[i] + halfDt * k2.v[i];
    }

    evalRhs(tmp, p, k3);
    for (int i = 0; i < 6; i++) {
        tmp.v[i] = s.v[i] + dt * k3.v[i];
    }

    evalRhs(tmp, p, k4);
    double sixth = dt / 6.0;
    for (int i = 0; i < 6; i++) {
        s.v[i] += sixth * (k1.v[i] + 2.0 * k2.v[i] + 2.0 * k3.v[i] + k4.v[i]);
    }
}

struct TrajectorySummary {
    State6 finalState;
    uint poincareCount;
    double maxNorm;
    double minU;
    double maxU;
    uint storedSamples;
}

TrajectorySummary integrateCoupledSystem(State6 init, const ref Params p, double dt, uint steps, uint sampleStride) {
    TrajectorySummary outSum;
    State6 cur = init;
    double prevZ = cur.v[2];

    outSum.poincareCount = 0;
    outSum.maxNorm = 0.0;
    outSum.minU = cur.v[3];
    outSum.maxU = cur.v[3];
    outSum.storedSamples = 0;

    for (uint step = 0; step < steps; step++) {
        rk4Step(cur, p, dt);

        if ((step % sampleStride) == 0 && outSum.storedSamples < MAX_TRAJ) {
            gTraj[outSum.storedSamples] = cur;
            outSum.storedSamples++;
        }

        // Upward Poincare section crossing at z = rho - 1
        double secZ = p.rho - 1.0;
        if (prevZ < secZ && cur.v[2] >= secZ && cur.v[0] > 0.0) {
            outSum.poincareCount++;
        }
        prevZ = cur.v[2];

        double n2 = cur.v[0] * cur.v[0] + cur.v[1] * cur.v[1] + cur.v[2] * cur.v[2]
                  + cur.v[3] * cur.v[3] + cur.v[4] * cur.v[4];
        if (n2 > outSum.maxNorm) outSum.maxNorm = n2;
        if (cur.v[3] < outSum.minU) outSum.minU = cur.v[3];
        if (cur.v[3] > outSum.maxU) outSum.maxU = cur.v[3];
    }

    outSum.finalState = cur;
    return outSum;
}
