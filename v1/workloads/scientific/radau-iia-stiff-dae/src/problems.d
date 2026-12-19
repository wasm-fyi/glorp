module problems;

import linalg : MAX_N;
import math_det;

@nogc nothrow:

enum ProblemKind {
    RobertsonODE = 0,
    RobertsonDAE = 1,
    OregonatorBZ = 2,
    Hires8 = 3,
}

struct StiffProblem {
    ProblemKind kind;
    int n;
    double t0;
    double tEnd;
    double hInit;
    double rtol;
    double atol;
    double[MAX_N] y0;
    double[MAX_N] massDiag;
}

StiffProblem makeProblem(ProblemKind kind) @safe {
    StiffProblem p;
    p.kind = kind;
    for (int i = 0; i < MAX_N; i++) {
        p.y0[i] = 0.0;
        p.massDiag[i] = 1.0;
    }

    final switch (kind) {
        case ProblemKind.RobertsonODE:
            p.n = 3;
            p.t0 = 0.0;
            p.tEnd = 1e4;
            p.hInit = 1e-6;
            p.rtol = 1e-6;
            p.atol = 1e-10;
            p.y0[0] = 1.0;
            p.y0[1] = 0.0;
            p.y0[2] = 0.0;
            break;
        case ProblemKind.RobertsonDAE:
            p.n = 3;
            p.t0 = 0.0;
            p.tEnd = 1e4;
            p.hInit = 1e-6;
            p.rtol = 1e-6;
            p.atol = 1e-10;
            p.y0[0] = 1.0;
            p.y0[1] = 0.0;
            p.y0[2] = 0.0;
            p.massDiag[2] = 0.0; // Index-1 algebraic conservation constraint
            break;
        case ProblemKind.OregonatorBZ:
            // Belousov-Zhabotinsky Oregonator stiff chemical oscillator
            p.n = 3;
            p.t0 = 0.0;
            p.tEnd = 30.0;
            p.hInit = 1e-4;
            p.rtol = 1e-6;
            p.atol = 1e-9;
            p.y0[0] = 1.0;
            p.y0[1] = 2.0;
            p.y0[2] = 3.0;
            break;
        case ProblemKind.Hires8:
            // Hairer-Wanner HIRES 8-species stiff chemical reaction network
            p.n = 8;
            p.t0 = 0.0;
            p.tEnd = 321.8122;
            p.hInit = 1e-4;
            p.rtol = 1e-6;
            p.atol = 1e-9;
            p.y0[0] = 1.0;
            p.y0[7] = 0.0057;
            break;
    }
    return p;
}

void evalRhs(const(StiffProblem)* p, double t, const(double)* y, double* f) @trusted {
    final switch (p.kind) {
        case ProblemKind.RobertsonODE: {
            double y1 = y[0], y2 = y[1], y3 = y[2];
            f[0] = -0.04 * y1 + 1.0e4 * y2 * y3;
            f[1] =  0.04 * y1 - 1.0e4 * y2 * y3 - 3.0e7 * y2 * y2;
            f[2] =  3.0e7 * y2 * y2;
            break;
        }
        case ProblemKind.RobertsonDAE: {
            double y1 = y[0], y2 = y[1], y3 = y[2];
            f[0] = -0.04 * y1 + 1.0e4 * y2 * y3;
            f[1] =  0.04 * y1 - 1.0e4 * y2 * y3 - 3.0e7 * y2 * y2;
            f[2] =  y1 + y2 + y3 - 1.0;
            break;
        }
        case ProblemKind.OregonatorBZ: {
            // Classic Field-Noyes Oregonator:
            // y1' = 77.27 * (y2 + y1 * (1 - 8.375e-6 * y1 - y2))
            // y2' = (y3 - (1 + y1) * y2) / 77.27
            // y3' = 0.161 * (y1 - y3)
            double y1 = y[0], y2 = y[1], y3 = y[2];
            f[0] = 77.27 * (y2 + y1 * (1.0 - 8.375e-6 * y1 - y2));
            f[1] = (y3 - (1.0 + y1) * y2) / 77.27;
            f[2] = 0.161 * (y1 - y3);
            break;
        }
        case ProblemKind.Hires8: {
            f[0] = -1.71 * y[0] + 0.43 * y[1] + 8.32 * y[2] + 0.0007;
            f[1] =  1.71 * y[0] - 8.75 * y[1];
            f[2] = -10.03 * y[2] + 0.43 * y[3] + 0.035 * y[4];
            f[3] =  8.32 * y[1] + 1.71 * y[2] - 1.12 * y[3];
            f[4] = -1.745 * y[4] + 0.43 * y[5] + 0.43 * y[6];
            f[5] = -280.0 * y[5] * y[7] + 0.69 * y[3] + 1.71 * y[4] - 0.43 * y[5] + 0.69 * y[6];
            f[6] =  280.0 * y[5] * y[7] - 1.81 * y[6];
            f[7] = -280.0 * y[5] * y[7] + 1.81 * y[6];
            break;
        }
    }
    cast(void)t;
}

void evalJacobian(const(StiffProblem)* p, double t, const(double)* y, double* J) @trusted {
    int n = p.n;
    for (int i = 0; i < n * n; i++) J[i] = 0.0;

    final switch (p.kind) {
        case ProblemKind.RobertsonODE: {
            double y2 = y[1], y3 = y[2];
            J[0 * n + 0] = -0.04;
            J[0 * n + 1] =  1.0e4 * y3;
            J[0 * n + 2] =  1.0e4 * y2;
            J[1 * n + 0] =  0.04;
            J[1 * n + 1] = -1.0e4 * y3 - 6.0e7 * y2;
            J[1 * n + 2] = -1.0e4 * y2;
            J[2 * n + 1] =  6.0e7 * y2;
            break;
        }
        case ProblemKind.RobertsonDAE: {
            double y2 = y[1], y3 = y[2];
            J[0 * n + 0] = -0.04;
            J[0 * n + 1] =  1.0e4 * y3;
            J[0 * n + 2] =  1.0e4 * y2;
            J[1 * n + 0] =  0.04;
            J[1 * n + 1] = -1.0e4 * y3 - 6.0e7 * y2;
            J[1 * n + 2] = -1.0e4 * y2;
            J[2 * n + 0] =  1.0;
            J[2 * n + 1] =  1.0;
            J[2 * n + 2] =  1.0;
            break;
        }
        case ProblemKind.OregonatorBZ: {
            double y1 = y[0], y2 = y[1];
            J[0 * n + 0] = 77.27 * (1.0 - 2.0 * 8.375e-6 * y1 - y2);
            J[0 * n + 1] = 77.27 * (1.0 - y1);
            J[1 * n + 0] = -y2 / 77.27;
            J[1 * n + 1] = -(1.0 + y1) / 77.27;
            J[1 * n + 2] =  1.0 / 77.27;
            J[2 * n + 0] =  0.161;
            J[2 * n + 2] = -0.161;
            break;
        }
        case ProblemKind.Hires8: {
            double y5 = y[5], y7 = y[7];
            J[0 * n + 0] = -1.71; J[0 * n + 1] = 0.43; J[0 * n + 2] = 8.32;
            J[1 * n + 0] =  1.71; J[1 * n + 1] = -8.75;
            J[2 * n + 2] = -10.03; J[2 * n + 3] = 0.43; J[2 * n + 4] = 0.035;
            J[3 * n + 1] =  8.32; J[3 * n + 2] = 1.71; J[3 * n + 3] = -1.12;
            J[4 * n + 4] = -1.745; J[4 * n + 5] = 0.43; J[4 * n + 6] = 0.43;
            J[5 * n + 3] =  0.69; J[5 * n + 4] = 1.71; J[5 * n + 5] = -280.0 * y7 - 0.43; J[5 * n + 6] = 0.69; J[5 * n + 7] = -280.0 * y5;
            J[6 * n + 5] =  280.0 * y7; J[6 * n + 6] = -1.81; J[6 * n + 7] = 280.0 * y5;
            J[7 * n + 5] = -280.0 * y7; J[7 * n + 6] =  1.81; J[7 * n + 7] = -280.0 * y5;
            break;
        }
    }
    cast(void)t;
}
