module main;

import types;
import mesh;
import coarse_grid;
import schwarz;

private void digestSummary(void* hasher, int n, const ref SchwarzSummary s) {
    ulong[2] hdr = [
        cast(ulong)s.iters,
        cast(ulong)quantize64(s.final_rel_res, 1e9)
    ];
    blake3_hasher_update(hasher, hdr.ptr, hdr.sizeof);

    ulong* qu = cast(ulong*)glorp_malloc(cast(size_t)n * ulong.sizeof);
    for (int i = 0; i < n; i++) {
        qu[i] = cast(ulong)quantize64(s.u[i], 1e6);
    }
    blake3_hasher_update(hasher, qu, cast(size_t)n * ulong.sizeof);
    glorp_free(qu);

    ulong* qh = cast(ulong*)glorp_malloc(cast(size_t)s.iters * ulong.sizeof);
    for (int i = 0; i < s.iters; i++) {
        qh[i] = cast(ulong)quantize64(s.res_hist[i], 1e7);
    }
    blake3_hasher_update(hasher, qh, cast(size_t)s.iters * ulong.sizeof);
    glorp_free(qh);
}

extern (C) ulong benchmark() {
    glorp_heap_reset();

    const int nx = 32;
    const int ny = 32;
    const int n = nx * ny;
    double* rhs = cast(double*)glorp_malloc(cast(size_t)n * double.sizeof);

    CsrMatrix A = buildPdeMeshCsr(nx, ny, rhs);
    int num_doms = 0;
    SubdomainBlock* doms = buildOverlappingSubdomains(A, nx, ny, 4, 4, 2, &num_doms);
    CoarseGrid cg = buildCoarseGrid(A, doms, num_doms);

    SchwarzSummary ras = solveAdditiveSchwarz(A, doms, num_doms, cg, rhs, 40, 1e-8);
    SchwarzSummary ms  = solveMultiplicativeSchwarz(A, doms, num_doms, cg, rhs, 30, 1e-8);

    ubyte[2048] hasher_buf;
    blake3_hasher_init(hasher_buf.ptr);
    digestSummary(hasher_buf.ptr, n, ras);
    digestSummary(hasher_buf.ptr, n, ms);

    ubyte[32] out_digest;
    blake3_hasher_finalize(hasher_buf.ptr, out_digest.ptr, 32);

    ulong res = 0;
    for (int i = 0; i < 8; i++) {
        res |= (cast(ulong)out_digest[i]) << (i * 8);
    }
    return res;
}
