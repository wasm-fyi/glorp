module main;

import solver : runConeSolverBenchmark;

@nogc nothrow:

extern(C) ulong benchmark() {
    return runConeSolverBenchmark();
}
