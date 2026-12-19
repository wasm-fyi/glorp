module main;

import solver;

extern(C) nothrow @nogc ulong benchmark() {
    return runDetonationSimulation();
}
