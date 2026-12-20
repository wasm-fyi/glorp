module main;

import felt252;
import cairo_isa;
import cairo_programs;
import cairo_vm;

@nogc nothrow:

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    ulong XXH64(const(void)* input, size_t len, ulong seed);
}

extern(C) ulong benchmark() {
    glorp_heap_reset();

    CairoProgram[4] progs;
    progs[0] = buildFibCassiniProgram();
    progs[1] = buildFactorialCallProgram();
    progs[2] = buildHintVerifyProgram();
    progs[3] = buildPolyHornerProgram();

    ulong acc = 0x535441524B434149UL;
    uint failMask = 0;

    foreach (i; 0 .. 4) {
        VmResult r = runCairoProgram(progs[i]);
        if (!r.ok || r.finalTop.d[0] != progs[i].expectedResult) {
            failMask |= (1u << i);
        }
        ulong[5] pkt = [
            r.steps,
            r.traceHash,
            r.memHash,
            r.finalTop.d[0],
            r.finalTop.d[3]
        ];
        acc = XXH64(pkt.ptr, pkt.sizeof, acc ^ cast(ulong)i);
        acc = XXH64(r.blakeCommit.ptr, r.blakeCommit.sizeof, acc);
    }

    if (failMask != 0) {
        return 0xBADCA12000000000UL | failMask;
    }
    return acc;
}
