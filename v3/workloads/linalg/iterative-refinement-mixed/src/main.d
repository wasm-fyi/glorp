module main;

import types;
import refine;

extern (C) @nogc nothrow:

private ulong fnv1aU64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private long quantize(double v, double scale) {
    double s = v * scale;
    return cast(long)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

export ulong benchmark() {
    RefineWorkspace* ws = &gWork;
    const size_t[3] sizes = [48, 64, 96];

    ulong acc = 14695981039346656037UL;

    for (size_t idx = 0; idx < 3; idx++) {
        size_t n = sizes[idx];
        buildIllConditionedSystem(ws, n, idx, 0x9e3779b97f4a7c15UL ^ (idx * 0x10001UL));
        RefineStats st = runMixedIterativeRefinement(ws, n);

        acc = fnv1aU64(acc, cast(ulong)st.iters);
        acc = fnv1aU64(acc, cast(ulong)quantize(st.initErr, 1e8));
        acc = fnv1aU64(acc, cast(ulong)quantize(st.finalErr, 1e14));
        acc = fnv1aU64(acc, cast(ulong)quantize(st.relBackwardErr, 1e14));

        for (size_t i = 0; i < n; i++) {
            acc = fnv1aU64(acc, cast(ulong)quantize(ws.x64[i], 1e8));
        }
    }

    return acc;
}
