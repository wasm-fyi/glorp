module main;

import ub_types;
import workload;

extern (C) ulong benchmark() nothrow @nogc {
    glorp_heap_reset();
    return runAllSuites();
}
