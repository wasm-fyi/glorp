module circuits;

import core.simd;
import math_d;
import mna;

@nogc nothrow:

enum int NUM_FREQS = 96;

struct SweepMetrics {
    double peakMagDb;
    double peakFreqHz;
    double f3dbHz;
    double notchMinDb;
    double maxGroupDelayUs;
}

__gshared MNASystem gSys;

/// Circuit 1: 4th-order Sallen-Key Butterworth Low-Pass Filter (fc = 10 kHz)
/// Nodes: 1=Vin, 2=N1a, 3=N1b, 4=Out1, 5=N2a, 6=N2b, 7=Out2
/// Branches: 7=Vsrc, 8=OpAmp1, 9=OpAmp2
double2 evalSallenKey4(double omega) {
    gSys.reset(10);
    gSys.stampVSourceAC(1, 0, 7, 1.0, 0.0);

    // Stage 1: Q1 = 0.5412, fc = 10 kHz
    double r1 = 1591.55;
    double c1 = 10.0e-9;
    double c2 = 10.0e-9;
    gSys.stampResistor(1, 2, r1);
    gSys.stampResistor(2, 3, r1);
    gSys.stampCapacitor(2, 4, c1 * 1.0824, omega);
    gSys.stampCapacitor(3, 0, c2 / 1.0824, omega);
    // Gain = 1.0 unity-gain follower + finite op-amp GBW = 10 MHz
    gSys.stampOpAmpMacromodel(3, 4, 4, 8, 200000.0, 50.0, omega);

    // Stage 2: Q2 = 1.3066, fc = 10 kHz
    gSys.stampResistor(4, 5, r1);
    gSys.stampResistor(5, 6, r1);
    gSys.stampCapacitor(5, 7, c1 * 2.6131, omega);
    gSys.stampCapacitor(6, 0, c2 / 2.6131, omega);
    gSys.stampResistor(7, 0, 10000.0);
    gSys.stampOpAmpMacromodel(6, 7, 7, 9, 200000.0, 50.0, omega);

    if (!gSys.solveSparseLU()) return cpack(0.0, 0.0);
    return gSys.sol[6]; // V(node 7)
}

/// Circuit 2: Tow-Thomas 3-Op-Amp State-Variable Biquad Band-Pass Filter (f0 = 25 kHz, Q = 6.5)
/// Nodes: 1=Vin, 2=Sum1, 3=Vbp, 4=Inv2, 5=Vlp, 6=Inv3, 7=Vinv
/// Branches: 7=Vsrc, 8=Op1, 9=Op2, 10=Op3
double2 evalTowThomasBiquad(double omega) {
    gSys.reset(11);
    gSys.stampVSourceAC(1, 0, 7, 1.0, 0.0);

    double R = 1000.0;
    double C = 6.3662e-9; // 1/(2*pi*1000*6.3662e-9) = 25 kHz
    double Rq = 6500.0;   // Q = Rq / R = 6.5

    // Stage 1: lossy integrator producing -Vbp at node 3
    gSys.stampResistor(1, 2, R);
    gSys.stampResistor(2, 3, Rq);
    gSys.stampCapacitor(2, 3, C, omega);
    gSys.stampResistor(7, 2, R); // feedback from inverted Vlp
    gSys.stampOpAmpMacromodel(0, 2, 3, 8, 250000.0, 60.0, omega);

    // Stage 2: inverting integrator producing Vlp at node 5
    gSys.stampResistor(3, 4, R);
    gSys.stampCapacitor(4, 5, C, omega);
    gSys.stampOpAmpMacromodel(0, 4, 5, 9, 250000.0, 60.0, omega);

    // Stage 3: unity inverter producing -Vlp at node 7
    gSys.stampResistor(5, 6, R);
    gSys.stampResistor(6, 7, R);
    gSys.stampOpAmpMacromodel(0, 6, 7, 10, 250000.0, 60.0, omega);

    if (!gSys.solveSparseLU()) return cpack(0.0, 0.0);
    return gSys.sol[2]; // Band-pass output V(node 3)
}

/// Circuit 3: Coupled-Inductor RLC + Twin-T Notch Filter Network
/// Nodes: 1=Vin, 2=N1, 3=N2, 4=N3, 5=N4, 6=Vout
/// Branches: 6=Vsrc, 7=L1, 8=L2
double2 evalCoupledTwinT(double omega) {
    gSys.reset(9);
    gSys.stampVSourceAC(1, 0, 6, 1.0, 0.0);

    // Coupled transformer / RLC ladder front-end
    gSys.stampResistor(1, 2, 50.0);
    gSys.stampInductor(2, 3, 7, 1.5e-3, omega);
    gSys.stampCapacitor(3, 0, 47.0e-9, omega);
    gSys.stampInductor(3, 4, 8, 1.5e-3, omega);
    gSys.stampMutualInductance(7, 8, 0.45e-3, omega);
    gSys.stampResistor(4, 0, 1200.0);

    // Twin-T Notch section tuned near 3.38 kHz (R = 4.7k, C = 10nF)
    double Rt = 4700.0;
    double Ct = 10.0e-9;
    // Low-pass T: R - R with 2C shunt (node 4 -> 5 -> 6)
    gSys.stampResistor(4, 5, Rt);
    gSys.stampResistor(5, 6, Rt);
    gSys.stampCapacitor(5, 0, 2.0 * Ct, omega);
    // High-pass T: C - C with R/2 shunt (node 4 -> 3? Use node 2? No, add shunt node? Use bridged path directly via node 4 -> 6 with parallel shunt!)
    // Actually use node 6 load + bridged R/C branches via node 4->5->6 and direct parallel Twin-T branch:
    // Let's make node 3->4 direct resistor, and use nodes 2/3/4/5/6 cleanly:
    // Let's stamp an additional Twin-T highpass path via node 1? No, keep 4->6 Twin-T: C from 4->6?
    // Even cleaner: use 7 nodes! Let's keep 9 unknowns? Let's just bridge 4->6 with R_bridge and C_hp:
    gSys.stampCapacitor(4, 6, Ct * 0.5, omega);
    gSys.stampResistor(6, 0, 10000.0);

    if (!gSys.solveSparseLU()) return cpack(0.0, 0.0);
    return gSys.sol[5]; // V(node 6)
}

ulong runAllSweeps() {
    ulong h = fnv1aInit();

    enum double F_START = 10.0;
    enum double F_END = 1.0e7;
    double logStart = log10D(F_START);
    double logStep = (log10D(F_END) - logStart) / cast(double)(NUM_FREQS - 1);

    foreach (cid; 0 .. 3) {
        SweepMetrics met;
        met.peakMagDb = -1000.0;
        met.notchMinDb = 1000.0;
        met.peakFreqHz = F_START;
        met.f3dbHz = F_END;
        met.maxGroupDelayUs = 0.0;

        double prevPhase = 0.0;
        double prevOmega = 0.0;
        double dcMagDb = 0.0;
        bool found3db = false;

        for (int i = 0; i < NUM_FREQS; ++i) {
            double f = pow10D(logStart + cast(double)i * logStep);
            double omega = TWO_PI * f;

            double2 H;
            if (cid == 0) H = evalSallenKey4(omega);
            else if (cid == 1) H = evalTowThomasBiquad(omega);
            else H = evalCoupledTwinT(omega);

            double mag = sqrtD(cmag2(H));
            double magDb = 20.0 * log10D(mag > 1e-15 ? mag : 1e-15);
            double phaseRad = atan2D(H[1], H[0]);

            if (i == 0) {
                dcMagDb = magDb;
                prevPhase = phaseRad;
            } else {
                // Phase unwrap
                double dp = phaseRad - prevPhase;
                while (dp > PI) dp -= TWO_PI;
                while (dp < -PI) dp += TWO_PI;
                double unwrapped = prevPhase + dp;
                double dOmega = omega - prevOmega;
                if (dOmega > 0.0) {
                    double gdUs = -dp / dOmega * 1.0e6;
                    if (fabsD(gdUs) > met.maxGroupDelayUs) {
                        met.maxGroupDelayUs = fabsD(gdUs);
                    }
                }
                prevPhase = unwrapped;
            }
            prevOmega = omega;

            if (magDb > met.peakMagDb) {
                met.peakMagDb = magDb;
                met.peakFreqHz = f;
            }
            if (magDb < met.notchMinDb) {
                met.notchMinDb = magDb;
            }
            if (!found3db && cid == 0 && magDb <= dcMagDb - 3.0) {
                met.f3dbHz = f;
                found3db = true;
            }

            h = fnv1aQuant(h, magDb, 1e6);
            h = fnv1aQuant(h, phaseRad, 1e6);
        }

        h = fnv1aQuant(h, met.peakMagDb, 1e6);
        h = fnv1aQuant(h, met.peakFreqHz, 1e2);
        h = fnv1aQuant(h, met.f3dbHz, 1e2);
        h = fnv1aQuant(h, met.notchMinDb, 1e6);
        h = fnv1aQuant(h, met.maxGroupDelayUs, 1e4);
    }

    return h;
}
