module main;

import marangoni;

extern(C) @nogc nothrow:

private __gshared MarangoniState g_state;

private ulong fnv1aU64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

ulong benchmark() {
    initMarangoni(&g_state);
    stepMarangoni(&g_state, 28, 0.35f);

    CellMetrics m = measureMarangoni(&g_state);
    if (m.surface_ke <= 0.0001f || m.mean_temp < 0.2f || m.mean_temp > 0.95f) {
        return 0xDEAD0001UL;
    }

    ulong h = 14695981039346656037UL;
    for (int i = 0; i < NCELLS; i++) {
        int qt = cast(int)(g_state.temp[i] * 10000.0f);
        int qu = cast(int)(g_state.u[i] * 10000.0f);
        int qv = cast(int)(g_state.v[i] * 10000.0f);
        ulong packed = (cast(ulong)cast(uint)qt << 32) ^ (cast(ulong)cast(uint)qu << 16) ^ cast(ulong)cast(uint)qv;
        h = fnv1aU64(h, packed);
    }
    h = fnv1aU64(h, cast(ulong)cast(int)(m.surface_ke * 100000.0f));
    h = fnv1aU64(h, cast(ulong)cast(int)(m.nusselt * 10000.0f));
    h = fnv1aU64(h, cast(ulong)cast(int)(m.max_surface_u * 100000.0f));
    return h;
}
