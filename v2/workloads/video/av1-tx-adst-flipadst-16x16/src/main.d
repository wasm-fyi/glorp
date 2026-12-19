module main;

import blocks;

@nogc nothrow:

extern(C) ulong benchmark() {
    return runTransformBench();
}
