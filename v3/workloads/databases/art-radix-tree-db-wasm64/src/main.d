module main;

import types;
import workload;

extern(C) @nogc nothrow:

ulong benchmark() {
    glorp_heap_reset();
    ulong katErr = verifyArtKat();
    if (katErr != 0) return katErr;

    glorp_heap_reset();
    return runArtWorkload();
}
