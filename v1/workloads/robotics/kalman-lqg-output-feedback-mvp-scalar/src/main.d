module main;

import math_simd;
import lqg;

@nogc nothrow:

ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    h ^= h >> 33;
    return h;
}

ulong quantMix(ulong h, double v, double scale) {
    double s = v * scale;
    if (s > 2147483000.0) s = 2147483000.0;
    else if (s < -2147483000.0) s = -2147483000.0;
    int q = cast(int)s;
    return mix64(h, cast(ulong)cast(uint)q);
}

extern(C) ulong benchmark() {
    LqgPlant plant = create3MassFlexiblePlant();
    LqgController ctrl;

    if (!solveLqrDare(plant, ctrl)) {
        return 0xDEAD0001UL;
    }
    initKalman(ctrl);

    Rng rng;
    rng.seed(0x4C51474B414C4D4EUL);

    double[NX] x_true = [0.42, -0.15, -0.30, 0.12, 0.36, 0.18];
    double[NY] y_meas = 0.0;
    double[NX] x_ref = 0.0;

    ulong hash = 14695981039346656037UL;
    double estErrSum = 0.0;
    double trackErrSum = 0.0;

    enum int STEPS = 420;
    foreach (step; 0 .. STEPS) {
        // 1. Noisy partial measurement y = C*x_true + v_k
        double g0, g1;
        rng.nextGaussianPair(g0, g1);
        y_meas[0] = plant.C[0][0] * x_true[0] + plant.vStd[0] * g0;
        y_meas[1] = plant.C[1][4] * x_true[4] + plant.vStd[1] * g1;

        // 2. Kalman state estimation
        if (!kalmanStep(plant, ctrl, y_meas)) {
            return 0xDEAD0002UL;
        }

        // 3. Piecewise step reference on mass positions (velocities target 0)
        double refAmp = (step < 140) ? 0.0 : ((step < 280) ? 0.28 : -0.22);
        x_ref[0] = refAmp;
        x_ref[2] = refAmp * 0.85;
        x_ref[4] = refAmp;

        // 4. LQR state-feedback on Kalman estimate: u = -K*(x_hat - x_ref)
        double[NU] u_cmd = 0.0;
        foreach (i; 0 .. NU) {
            double sum = 0.0;
            foreach (j; 0 .. NX) {
                sum -= ctrl.K_lqr[i][j] * (ctrl.x_hat[j] - x_ref[j]);
            }
            // Actuator saturation limit
            if (sum > 18.0) sum = 18.0;
            else if (sum < -18.0) sum = -18.0;
            u_cmd[i] = sum;
            ctrl.last_u[i] = sum;
        }

        // 5. Advance true plant with Gaussian process noise w_k
        double[NX] Ax;
        mat6Vec(plant.A, x_true, Ax);
        double[NX] w;
        rng.nextGaussianPair(w[0], w[1]);
        rng.nextGaussianPair(w[2], w[3]);
        rng.nextGaussianPair(w[4], w[5]);
        foreach (i; 0 .. NX) {
            x_true[i] = Ax[i] + plant.B[i][0] * u_cmd[0] + plant.B[i][1] * u_cmd[1] + plant.wStd[i] * w[i];
        }

        // Accumulate steady-state estimation & tracking errors
        if (step >= 60) {
            foreach (i; 0 .. NX) {
                double e = x_true[i] - ctrl.x_hat[i];
                estErrSum += e * e;
            }
            trackErrSum += (x_true[2] - x_ref[2]) * (x_true[2] - x_ref[2]);
        }

        if ((step & 7) == 0) {
            foreach (i; 0 .. NX) {
                hash = quantMix(hash, ctrl.x_hat[i], 100000.0);
                hash = quantMix(hash, ctrl.P_est[i][i], 100000.0);
            }
            hash = quantMix(hash, u_cmd[0], 10000.0);
            hash = quantMix(hash, u_cmd[1], 10000.0);
        }
    }

    // Assemble combined 12x12 LQG closed-loop matrix at steady state & hash its Frobenius norm
    assembleAugmentedClosedLoop(plant, ctrl);
    double frob2 = 0.0;
    foreach (i; 0 .. 2 * NX)
        foreach (j; 0 .. 2 * NX)
            frob2 += ctrl.A_cl[i][j] * ctrl.A_cl[i][j];
    hash = quantMix(hash, sqrt_hw(frob2), 100000.0);

    // Verify Kalman estimation & LQR regulation both converged cleanly
    double estRmse = sqrt_hw(estErrSum / cast(double)((STEPS - 60) * NX));
    double trackRmse = sqrt_hw(trackErrSum / cast(double)(STEPS - 60));
    if (estRmse > 0.08 || trackRmse > 0.16) {
        return 0xDEAD0003UL;
    }

    return hash;
}
