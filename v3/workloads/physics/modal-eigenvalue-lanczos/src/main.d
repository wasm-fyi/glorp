module main;

import types;
import fem_assembly;
import lanczos;

private ulong mix64(ulong h, ulong v) {
    ulong z = h ^ v;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

private ulong quantize(double v, double scale) {
    double s = v * scale;
    long q = (s >= 0.0) ? cast(long)(s + 0.5) : cast(long)(s - 0.5);
    return cast(ulong)q;
}

private ulong hashModes(ref LanczosWorkspace ws, int count, ulong h) {
    h = mix64(h, cast(ulong)ws.numDof);
    h = mix64(h, cast(ulong)ws.K.nnz);
    h = mix64(h, cast(ulong)ws.A.totalBand);
    h = mix64(h, cast(ulong)count);

    for (int m = 0; m < count; m++) {
        h = mix64(h, quantize(ws.freqsHz[m], 1e4));
        h = mix64(h, quantize(ws.residuals[m], 1e6));
        // Hash canonicalized mode shape (flip sign if max component < 0)
        int maxIdx = 0;
        double maxAbs = 0.0;
        for (int i = 0; i < ws.numDof; i++) {
            double v = ws.modes[m][i];
            double av = (v < 0.0) ? -v : v;
            if (av > maxAbs) {
                maxAbs = av;
                maxIdx = i;
            }
        }
        double sign = (ws.modes[m][maxIdx] < 0.0) ? -1.0 : 1.0;
        for (int i = 0; i < ws.numDof; i += 4) {
            h = mix64(h, quantize(ws.modes[m][i] * sign, 1e5));
        }
    }
    return h;
}

extern (C) ulong benchmark() {
    ulong acc = 0xCBF29CE484222325UL;

    // Assembly 0: Ribbed L-Bracket Cantilever at two spectral shifts
    buildLBracketAssembly(g_ws);
    int c0 = runShiftInvertLanczos(g_ws, 10.0);
    acc = hashModes(g_ws, c0, acc);
    int c1 = runShiftInvertLanczos(g_ws, 1200.0);
    acc = hashModes(g_ws, c1, acc);

    // Assembly 1: Ribbed Arch Bridge Truss Frame
    buildArchTrussAssembly(g_ws);
    int c2 = runShiftInvertLanczos(g_ws, 25.0);
    acc = hashModes(g_ws, c2, acc);

    return acc;
}
