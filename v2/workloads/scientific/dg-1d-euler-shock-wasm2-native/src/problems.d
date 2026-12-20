module problems;

import basis;
import euler;
import math_det;
import rkdg;

@nogc nothrow:

// Project an initial condition function onto Legendre modal basis using 5-point Gauss-Legendre quadrature.
void projectSod(ref DGWorkspace ws, const ref SolverConfig cfg) pure @safe {
    double dx = (cfg.xMax - cfg.xMin) / cast(double)cfg.nCells;
    for (int j = 0; j < cfg.nCells; j++) {
        double xc = cfg.xMin + (cast(double)j + 0.5) * dx;
        for (int q = 0; q < NQUAD; q++) {
            double x = xc + 0.5 * dx * GL_NODES[q];
            Cons U = (x < 0.5)
                ? primToCons(1.0, 0.0, 1.0)
                : primToCons(0.125, 0.0, 0.1);
            for (int k = 0; k < cfg.nModes; k++) {
                double pw = ws.tbl.projW[q][k];
                ws.u[j][0][k] += pw * U.rho;
                ws.u[j][1][k] += pw * U.mom;
                ws.u[j][2][k] += pw * U.eng;
            }
        }
    }
}

// Shu-Osher Mach-3 shock interacting with sinusoidal density entropy wave
void projectShuOsher(ref DGWorkspace ws, const ref SolverConfig cfg) pure @safe {
    double dx = (cfg.xMax - cfg.xMin) / cast(double)cfg.nCells;
    for (int j = 0; j < cfg.nCells; j++) {
        double xc = cfg.xMin + (cast(double)j + 0.5) * dx;
        for (int q = 0; q < NQUAD; q++) {
            double x = xc + 0.5 * dx * GL_NODES[q];
            Cons U;
            if (x < -4.0) {
                U = primToCons(3.857143, 2.629369, 10.333333);
            } else {
                double rho = 1.0 + 0.2 * detSin(5.0 * x);
                U = primToCons(rho, 0.0, 1.0);
            }
            for (int k = 0; k < cfg.nModes; k++) {
                double pw = ws.tbl.projW[q][k];
                ws.u[j][0][k] += pw * U.rho;
                ws.u[j][1][k] += pw * U.mom;
                ws.u[j][2][k] += pw * U.eng;
            }
        }
    }
}

// Lax strong contact & shock tube problem (solved with Roe flux + Harten entropy fix)
void projectLax(ref DGWorkspace ws, const ref SolverConfig cfg) pure @safe {
    double dx = (cfg.xMax - cfg.xMin) / cast(double)cfg.nCells;
    for (int j = 0; j < cfg.nCells; j++) {
        double xc = cfg.xMin + (cast(double)j + 0.5) * dx;
        for (int q = 0; q < NQUAD; q++) {
            double x = xc + 0.5 * dx * GL_NODES[q];
            Cons U = (x < 0.5)
                ? primToCons(0.445, 0.698, 3.528)
                : primToCons(0.5, 0.0, 0.571);
            for (int k = 0; k < cfg.nModes; k++) {
                double pw = ws.tbl.projW[q][k];
                ws.u[j][0][k] += pw * U.rho;
                ws.u[j][1][k] += pw * U.mom;
                ws.u[j][2][k] += pw * U.eng;
            }
        }
    }
}

SolverMetrics runSodBenchmark(ref DGWorkspace ws) pure @safe {
    clearWorkspace(ws);
    SolverConfig cfg;
    cfg.nCells = 100;
    cfg.nModes = 3; // P2
    cfg.xMin = 0.0;
    cfg.xMax = 1.0;
    cfg.tEnd = 0.20;
    cfg.cfl = 0.85;
    cfg.tvbM = 20.0;
    cfg.flux = FluxType.HLLC;
    cfg.bc = BCType.Transmissive;

    projectSod(ws, cfg);
    return runSSPRK3(ws, cfg);
}

SolverMetrics runShuOsherBenchmark(ref DGWorkspace ws) pure @safe {
    clearWorkspace(ws);
    SolverConfig cfg;
    cfg.nCells = 140;
    cfg.nModes = 4; // P3
    cfg.xMin = -5.0;
    cfg.xMax = 5.0;
    cfg.tEnd = 1.80;
    cfg.cfl = 0.75;
    cfg.tvbM = 50.0;
    cfg.flux = FluxType.HLLC;
    cfg.bc = BCType.Transmissive;

    projectShuOsher(ws, cfg);
    return runSSPRK3(ws, cfg);
}

SolverMetrics runLaxBenchmark(ref DGWorkspace ws) pure @safe {
    clearWorkspace(ws);
    SolverConfig cfg;
    cfg.nCells = 100;
    cfg.nModes = 3; // P2
    cfg.xMin = 0.0;
    cfg.xMax = 1.0;
    cfg.tEnd = 0.14;
    cfg.cfl = 0.80;
    cfg.tvbM = 25.0;
    cfg.flux = FluxType.Roe;
    cfg.bc = BCType.Transmissive;

    projectLax(ws, cfg);
    return runSSPRK3(ws, cfg);
}
