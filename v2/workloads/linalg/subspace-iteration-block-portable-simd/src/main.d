module main;

import types;
import subspace;

private ulong digestSubspace(const ref SubspaceResult res, ulong seed) {
    size_t qlen = cast(size_t)(res.m + res.n * res.m + 3);
    ulong* qbuf = cast(ulong*)glorp_malloc(qlen * ulong.sizeof);
    size_t pos = 0;
    for (int j = 0; j < res.m; j++) {
        qbuf[pos++] = cast(ulong)quantize64(res.evals[j], 1e6);
    }
    for (int idx = 0; idx < res.n * res.m; idx++) {
        qbuf[pos++] = cast(ulong)quantize64(res.Q[idx], 1e6);
    }
    qbuf[pos++] = cast(ulong)res.iters;
    qbuf[pos++] = cast(ulong)quantize64(res.max_res_err, 1e9);
    qbuf[pos++] = cast(ulong)quantize64(res.ortho_err, 1e9);
    ulong h = XXH64(qbuf, pos * ulong.sizeof, seed);
    glorp_free(qbuf);
    return h;
}

extern (C) ulong benchmark() {
    glorp_heap_reset();

    double* A1 = buildClusteredSymMatrix(96, 0, 0x1111222233334444UL);
    SubspaceResult r1 = runSubspaceIteration(96, 8, 6, 40, 1e-8, A1, 0xaaaa1111bbbb2222UL);
    ulong h1 = digestSubspace(r1, 0x0102030405060708UL);

    double* A2 = buildClusteredSymMatrix(64, 1, 0x5555666677778888UL);
    SubspaceResult r2 = runSubspaceIteration(64, 6, 4, 50, 1e-7, A2, 0xcccc3333dddd4444UL);
    ulong h2 = digestSubspace(r2, 0x090a0b0c0d0e0f10UL);

    ulong[2] pair = [h1, h2];
    return XXH64(pair.ptr, pair.sizeof, 0xabcdef9876543210UL);
}
