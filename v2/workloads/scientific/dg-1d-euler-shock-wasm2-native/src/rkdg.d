module rkdg;

import basis;
import euler;
import limiter;
import math_det;

@nogc nothrow:

enum int MAX_CELLS = 200;

enum FluxType {
    HLLC,
    Roe
}

enum BCType {
    Transmissive,
    Reflective
}

struct SolverConfig {
    int nCells;
    int nModes;      // 3 for P2, 4 for P3
    double xMin;
    double xMax;
    double tEnd;
    double cfl;
    double tvbM;
    FluxType flux;
    BCType bc;
}

struct SolverMetrics {
    int steps;
    int troubledTotal;
    double totalMass;
    double totalMom;
    double totalEnergy;
    double densityTV;
    double l2Density;
    double maxMach;
    ulong fieldHash;
}

struct DGWorkspace {
    BasisTables tbl;
    double[MAX_MODES][3][MAX_CELLS] u;
    double[MAX_MODES][3][MAX_CELLS] u1;
    double[MAX_MODES][3][MAX_CELLS] u2;
    double[MAX_MODES][3][MAX_CELLS] rhs;
    Cons[MAX_CELLS] traceL;
    Cons[MAX_CELLS] traceR;
    Cons[MAX_CELLS + 1] ifaceFlux;
}

void clearWorkspace(ref DGWorkspace ws) pure @safe {
    initBasisTables(ws.tbl);
    for (int j = 0; j < MAX_CELLS; j++) {
        for (int v = 0; v < 3; v++) {
            for (int k = 0; k < MAX_MODES; k++) {
                ws.u[j][v][k] = 0.0;
                ws.u1[j][v][k] = 0.0;
                ws.u2[j][v][k] = 0.0;
                ws.rhs[j][v][k] = 0.0;
            }
        }
        ws.traceL[j] = Cons(0.0, 0.0, 0.0);
        ws.traceR[j] = Cons(0.0, 0.0, 0.0);
        ws.ifaceFlux[j] = Cons(0.0, 0.0, 0.0);
    }
    ws.ifaceFlux[MAX_CELLS] = Cons(0.0, 0.0, 0.0);
}

void computeRHS(
    ref DGWorkspace ws,
    const ref double[MAX_MODES][3][MAX_CELLS] state,
    const ref SolverConfig cfg,
    double dx
) pure @safe {
    int nCells = cfg.nCells;
    int nModes = cfg.nModes;
    double invDx = 1.0 / dx;

    // 1. Evaluate cell boundary traces at xi = -1 (traceL) and xi = +1 (traceR)
    for (int j = 0; j < nCells; j++) {
        double rL = state[j][0][0], mL = state[j][1][0], eL = state[j][2][0];
        double rR = rL, mR = mL, eR = eL;
        for (int k = 1; k < nModes; k++) {
            double fl = PHI_LEFT[k];
            rL += state[j][0][k] * fl;
            mL += state[j][1][k] * fl;
            eL += state[j][2][k] * fl;

            rR += state[j][0][k];
            mR += state[j][1][k];
            eR += state[j][2][k];
        }
        ws.traceL[j] = Cons(rL, mL, eL);
        ws.traceR[j] = Cons(rR, mR, eR);
    }

    // 2. Evaluate Riemann numerical fluxes at all N+1 cell interfaces
    bool refl = (cfg.bc == BCType.Reflective);
    for (int i = 0; i <= nCells; i++) {
        Cons UL, UR;
        if (i == 0) {
            UR = ws.traceL[0];
            UL = UR;
            if (refl) UL.mom = -UL.mom;
        } else if (i == nCells) {
            UL = ws.traceR[nCells - 1];
            UR = UL;
            if (refl) UR.mom = -UR.mom;
        } else {
            UL = ws.traceR[i - 1];
            UR = ws.traceL[i];
        }

        if (cfg.flux == FluxType.HLLC) {
            ws.ifaceFlux[i] = fluxHLLC(UL, UR);
        } else {
            ws.ifaceFlux[i] = fluxRoe(UL, UR);
        }
    }

    // 3. Volume integral (5-point Gauss-Legendre) + surface flux jump
    for (int j = 0; j < nCells; j++) {
        double[MAX_MODES][3] vol;
        for (int v = 0; v < 3; v++) {
            for (int k = 0; k < nModes; k++) {
                vol[v][k] = 0.0;
            }
        }

        // Volume quadrature only affects modes k >= 1 (since P_0' == 0)
        for (int q = 0; q < NQUAD; q++) {
            double rho = state[j][0][0];
            double mom = state[j][1][0];
            double eng = state[j][2][0];
            for (int k = 1; k < nModes; k++) {
                double pk = ws.tbl.phiQ[q][k];
                rho += state[j][0][k] * pk;
                mom += state[j][1][k] * pk;
                eng += state[j][2][k] * pk;
            }
            Cons Fq = physicalFlux(Cons(rho, mom, eng));
            for (int k = 1; k < nModes; k++) {
                double wd = ws.tbl.wDphiQ[q][k];
                vol[0][k] += wd * Fq.rho;
                vol[1][k] += wd * Fq.mom;
                vol[2][k] += wd * Fq.eng;
            }
        }

        Cons FL = ws.ifaceFlux[j];
        Cons FR = ws.ifaceFlux[j + 1];

        for (int k = 0; k < nModes; k++) {
            double scale = LEGENDRE_SCALE[k] * invDx;
            double fl = PHI_LEFT[k];
            ws.rhs[j][0][k] = scale * (vol[0][k] - (FR.rho - fl * FL.rho));
            ws.rhs[j][1][k] = scale * (vol[1][k] - (FR.mom - fl * FL.mom));
            ws.rhs[j][2][k] = scale * (vol[2][k] - (FR.eng - fl * FL.eng));
        }
    }
}

double computeMaxWaveSpeed(
    const ref double[MAX_MODES][3][MAX_CELLS] state,
    int nCells
) pure @safe {
    double maxSpeed = 1.0e-6;
    for (int j = 0; j < nCells; j++) {
        Prim W = consToPrim(Cons(state[j][0][0], state[j][1][0], state[j][2][0]));
        double s = detFabs(W.u) + W.c;
        if (s > maxSpeed) maxSpeed = s;
    }
    return maxSpeed;
}

SolverMetrics runSSPRK3(ref DGWorkspace ws, const ref SolverConfig cfg) pure @safe {
    int nCells = cfg.nCells;
    int nModes = cfg.nModes;
    double dx = (cfg.xMax - cfg.xMin) / cast(double)nCells;
    double cflFactor = cfg.cfl / cast(double)(2 * (nModes - 1) + 1);
    bool refl = (cfg.bc == BCType.Reflective);

    // Initial limiting pass
    int troubledTotal = applyTVBAndPositivityLimiter(ws.u, nCells, nModes, dx, cfg.tvbM, refl, ws.tbl);

    double t = 0.0;
    int steps = 0;
    enum int MAX_STEPS = 4000;

    while (t < cfg.tEnd - 1.0e-12 && steps < MAX_STEPS) {
        double maxSpeed = computeMaxWaveSpeed(ws.u, nCells);
        double dt = cflFactor * dx / maxSpeed;
        if (t + dt > cfg.tEnd) {
            dt = cfg.tEnd - t;
        }

        // SSP-RK3 Stage 1: u1 = u + dt * L(u)
        computeRHS(ws, ws.u, cfg, dx);
        for (int j = 0; j < nCells; j++) {
            for (int v = 0; v < 3; v++) {
                for (int k = 0; k < nModes; k++) {
                    ws.u1[j][v][k] = ws.u[j][v][k] + dt * ws.rhs[j][v][k];
                }
            }
        }
        troubledTotal += applyTVBAndPositivityLimiter(ws.u1, nCells, nModes, dx, cfg.tvbM, refl, ws.tbl);

        // SSP-RK3 Stage 2: u2 = 3/4 u + 1/4 u1 + 1/4 dt * L(u1)
        computeRHS(ws, ws.u1, cfg, dx);
        for (int j = 0; j < nCells; j++) {
            for (int v = 0; v < 3; v++) {
                for (int k = 0; k < nModes; k++) {
                    ws.u2[j][v][k] = 0.75 * ws.u[j][v][k]
                                   + 0.25 * (ws.u1[j][v][k] + dt * ws.rhs[j][v][k]);
                }
            }
        }
        troubledTotal += applyTVBAndPositivityLimiter(ws.u2, nCells, nModes, dx, cfg.tvbM, refl, ws.tbl);

        // SSP-RK3 Stage 3: u = 1/3 u + 2/3 u2 + 2/3 dt * L(u2)
        computeRHS(ws, ws.u2, cfg, dx);
        enum double ONE_THIRD = 1.0 / 3.0;
        enum double TWO_THIRDS = 2.0 / 3.0;
        for (int j = 0; j < nCells; j++) {
            for (int v = 0; v < 3; v++) {
                for (int k = 0; k < nModes; k++) {
                    ws.u[j][v][k] = ONE_THIRD * ws.u[j][v][k]
                                  + TWO_THIRDS * (ws.u2[j][v][k] + dt * ws.rhs[j][v][k]);
                }
            }
        }
        troubledTotal += applyTVBAndPositivityLimiter(ws.u, nCells, nModes, dx, cfg.tvbM, refl, ws.tbl);

        t += dt;
        steps++;
    }

    // Compute physical conservation & shock diagnostics + modal field checksum
    SolverMetrics m;
    m.steps = steps;
    m.troubledTotal = troubledTotal;
    m.totalMass = 0.0;
    m.totalMom = 0.0;
    m.totalEnergy = 0.0;
    m.densityTV = 0.0;
    m.l2Density = 0.0;
    m.maxMach = 0.0;

    ulong h = fnv1aInit();
    h = fnv1aMixU64(h, cast(ulong)steps);
    h = fnv1aMixU64(h, cast(ulong)troubledTotal);

    for (int j = 0; j < nCells; j++) {
        double rho = ws.u[j][0][0];
        double mom = ws.u[j][1][0];
        double eng = ws.u[j][2][0];
        m.totalMass += rho * dx;
        m.totalMom += mom * dx;
        m.totalEnergy += eng * dx;
        m.l2Density += rho * rho * dx;
        if (j > 0) {
            m.densityTV += detFabs(rho - ws.u[j - 1][0][0]);
        }
        Prim W = consToPrim(Cons(rho, mom, eng));
        double mach = detFabs(W.u) / W.c;
        if (mach > m.maxMach) m.maxMach = mach;

        for (int v = 0; v < 3; v++) {
            for (int k = 0; k < nModes; k++) {
                h = fnv1aMixDouble(h, ws.u[j][v][k]);
            }
        }
    }
    m.l2Density = detSqrt(m.l2Density);
    h = fnv1aMixDouble(h, m.totalMass);
    h = fnv1aMixDouble(h, m.totalMom);
    h = fnv1aMixDouble(h, m.totalEnergy);
    h = fnv1aMixDouble(h, m.densityTV);
    h = fnv1aMixDouble(h, m.l2Density);
    h = fnv1aMixDouble(h, m.maxMach);
    m.fieldHash = h;
    return m;
}
