module main;

import linalg;
import math_det;
import problems;
import radau;

@nogc nothrow:

extern(C) ulong benchmark() {
    ulong h = fnv1aInit();

    ProblemKind[4] suite = [
        ProblemKind.RobertsonODE,
        ProblemKind.RobertsonDAE,
        ProblemKind.OregonatorBZ,
        ProblemKind.Hires8,
    ];

    double[MAX_N] robOdeY;
    for (int idx = 0; idx < 4; idx++) {
        StiffProblem prob = makeProblem(suite[idx]);
        RadauResult r = solveRadauIIA(&prob);
        if (!r.converged) {
            return 0xDEAD0001UL + cast(ulong)idx;
        }

        // Physical invariants:
        // Robertson ODE mass conservation y1 + y2 + y3 == 1
        if (suite[idx] == ProblemKind.RobertsonODE) {
            double sum = r.y[0] + r.y[1] + r.y[2];
            if (detFabs(sum - 1.0) > 1e-7) return 0xDEAD0010UL;
            for (int i = 0; i < 3; i++) robOdeY[i] = r.y[i];
        }
        // Robertson DAE algebraic constraint & agreement with ODE formulation
        if (suite[idx] == ProblemKind.RobertsonDAE) {
            double sum = r.y[0] + r.y[1] + r.y[2];
            if (detFabs(sum - 1.0) > 1e-9) return 0xDEAD0011UL;
            if (detFabs(r.y[0] - robOdeY[0]) > 1e-4) return 0xDEAD0012UL;
        }

        for (int i = 0; i < prob.n; i++) {
            h = fnv1aMixDouble(h, r.y[i]);
        }
        h = fnv1aMixU64(h, cast(ulong)r.acceptedSteps);
        h = fnv1aMixU64(h, cast(ulong)r.rejectedSteps);
        h = fnv1aMixU64(h, cast(ulong)r.newtonIters);
        h = fnv1aMixU64(h, cast(ulong)r.luDecomps);
    }

    return h;
}
