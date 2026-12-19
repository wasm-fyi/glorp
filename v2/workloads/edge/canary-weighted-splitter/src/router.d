module router;

@nogc nothrow:

enum uint MAX_BACKENDS = 16;

enum uint ROUTE_SWRR     = 1;
enum uint ROUTE_STICKY   = 2;
enum uint ROUTE_FALLBACK = 3;

struct BackendNode {
    uint id;
    int configuredWeight;
    int effectiveWeight;
    int currentWeight;
    ubyte healthy;
    ubyte isCanary;
    double latencyEwma;
    ulong requestsServed;
}

struct RouteDecision {
    int backendIdx;
    uint mode;
}

struct CanaryRouter {
    BackendNode[MAX_BACKENDS] nodes;
    uint count;
    double canaryRatio;
    ulong stickyHits;
    ulong swrrHits;
    ulong fallbackHits;
}

void routerInit(CanaryRouter* r, uint numStable, uint numCanary) {
    r.count = 0;
    r.canaryRatio = 0.05;
    r.stickyHits = 0;
    r.swrrHits = 0;
    r.fallbackHits = 0;

    foreach (i; 0 .. numStable) {
        if (r.count >= MAX_BACKENDS) break;
        auto n = &r.nodes[r.count];
        n.id = 100u + i;
        n.configuredWeight = 100;
        n.effectiveWeight = 100;
        n.currentWeight = 0;
        n.healthy = 1;
        n.isCanary = 0;
        n.latencyEwma = 8.0 + cast(double)i * 0.5;
        n.requestsServed = 0;
        r.count++;
    }
    foreach (j; 0 .. numCanary) {
        if (r.count >= MAX_BACKENDS) break;
        auto n = &r.nodes[r.count];
        n.id = 200u + j;
        n.configuredWeight = 10;
        n.effectiveWeight = 10;
        n.currentWeight = 0;
        n.healthy = 1;
        n.isCanary = 1;
        n.latencyEwma = 7.5 + cast(double)j * 0.4;
        n.requestsServed = 0;
        r.count++;
    }
}

void routerSetCanaryRatio(CanaryRouter* r, double ratio) {
    if (ratio < 0.0) ratio = 0.0;
    if (ratio > 1.0) ratio = 1.0;
    r.canaryRatio = ratio;

    // Recompute effective weights smoothly using floating-point ratios -> saturating int
    double stableScale = 1.0 - ratio;
    double canaryScale = ratio * 4.0; // scaled relative to fewer canary pods
    foreach (i; 0 .. r.count) {
        auto n = &r.nodes[i];
        if (!n.healthy) {
            n.effectiveWeight = 0;
            continue;
        }
        double latPenalty = (n.latencyEwma > 20.0) ? (20.0 / n.latencyEwma) : 1.0;
        double scale = n.isCanary ? canaryScale : stableScale;
        int w = cast(int)(cast(double)n.configuredWeight * scale * latPenalty);
        if (w < 1 && (n.isCanary ? ratio > 0.0 : ratio < 1.0)) {
            w = 1;
        }
        n.effectiveWeight = w;
    }
}

// Lamping & Veach Jump Consistent Hash
int jumpConsistentHash(ulong key, int numBuckets) {
    if (numBuckets <= 1) return 0;
    long b = -1;
    long j = 0;
    ulong k = key;
    while (j < numBuckets) {
        b = j;
        k = k * 2862933555777941757UL + 1UL;
        j = cast(long)(cast(double)(b + 1) * (cast(double)(1L << 31) / cast(double)((k >> 33) + 1)));
    }
    return cast(int)b;
}

// Nginx-style Smooth Weighted Round Robin
int swrrSelect(CanaryRouter* r) {
    int best = -1;
    int totalWeight = 0;
    foreach (i; 0 .. cast(int)r.count) {
        auto n = &r.nodes[i];
        if (!n.healthy || n.effectiveWeight <= 0) continue;
        n.currentWeight += n.effectiveWeight;
        totalWeight += n.effectiveWeight;
        if (best < 0 || n.currentWeight > r.nodes[best].currentWeight) {
            best = i;
        }
    }
    if (best >= 0) {
        r.nodes[best].currentWeight -= totalWeight;
    }
    return best;
}

RouteDecision routeRequest(CanaryRouter* r, ulong cookieHash, double sampleLatencyMs) {
    RouteDecision dec;
    dec.backendIdx = -1;
    dec.mode = ROUTE_SWRR;

    if (cookieHash != 0UL) {
        // Decide cohort via consistent sticky hash
        uint cohortSlot = cast(uint)(cookieHash % 10000UL);
        uint canaryThreshold = cast(uint)(r.canaryRatio * 10000.0);
        bool wantCanary = (cohortSlot < canaryThreshold);

        int[MAX_BACKENDS] candidates;
        int nCand = 0;
        foreach (i; 0 .. cast(int)r.count) {
            if (r.nodes[i].healthy && ((r.nodes[i].isCanary != 0) == wantCanary)) {
                candidates[nCand++] = i;
            }
        }
        if (nCand > 0) {
            int pick = jumpConsistentHash(cookieHash, nCand);
            dec.backendIdx = candidates[pick];
            dec.mode = ROUTE_STICKY;
            r.stickyHits++;
        } else {
            dec.backendIdx = swrrSelect(r);
            dec.mode = ROUTE_FALLBACK;
            r.fallbackHits++;
        }
    } else {
        dec.backendIdx = swrrSelect(r);
        dec.mode = ROUTE_SWRR;
        r.swrrHits++;
    }

    if (dec.backendIdx >= 0) {
        auto b = &r.nodes[dec.backendIdx];
        b.requestsServed++;
        b.latencyEwma = b.latencyEwma * 0.95 + sampleLatencyMs * 0.05;
    }
    return dec;
}
