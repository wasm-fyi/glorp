module main;

import router;

@nogc nothrow:

__gshared CanaryRouter gRouter;

pragma(inline, true)
ulong splitmix64(ulong* state) {
    *state += 0x9E3779B97F4A7C15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

extern (C) ulong benchmark() {
    // 8 stable backends + 4 canary backends
    routerInit(&gRouter, 8u, 4u);
    ulong rng = 0x55AA33CC771199EEUL;
    ulong h = 14695981039346656037UL;

    double[4] stages = [0.05, 0.25, 0.50, 0.85];

    foreach (stageIdx; 0 .. 4) {
        routerSetCanaryRatio(&gRouter, stages[stageIdx]);

        // Simulate unhealthy canary node in stage 2 (drain & reroute)
        if (stageIdx == 2) {
            gRouter.nodes[9].healthy = 0;
            routerSetCanaryRatio(&gRouter, stages[stageIdx]);
        } else if (stageIdx == 3) {
            gRouter.nodes[9].healthy = 1;
            routerSetCanaryRatio(&gRouter, stages[stageIdx]);
        }

        foreach (req; 0 .. 5000) {
            ulong r = splitmix64(&rng);
            // 65% sticky cookie sessions (512 distinct sessions), 35% stateless SWRR
            ulong cookie = ((req % 20) < 13) ? ((r & 0x1FFUL) * 0x9E3779B97F4A7C15UL | 1UL) : 0UL;
            double lat = 5.0 + cast(double)((r >> 16) & 0x1F) * 0.4;
            RouteDecision dec = routeRequest(&gRouter, cookie, lat);
            h = fnv1a64(h, (cast(ulong)dec.backendIdx << 8) | cast(ulong)dec.mode);
        }
    }

    h = fnv1a64(h, gRouter.stickyHits);
    h = fnv1a64(h, gRouter.swrrHits);
    h = fnv1a64(h, gRouter.fallbackHits);
    foreach (i; 0 .. gRouter.count) {
        h = fnv1a64(h, gRouter.nodes[i].requestsServed);
        h = fnv1a64(h, cast(ulong)(cast(int)(gRouter.nodes[i].latencyEwma * 1000.0)));
    }
    return h;
}
