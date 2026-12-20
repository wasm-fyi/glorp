module main;

import circuits;

@nogc nothrow:

extern(C) ulong benchmark() {
    return runAllSweeps();
}
