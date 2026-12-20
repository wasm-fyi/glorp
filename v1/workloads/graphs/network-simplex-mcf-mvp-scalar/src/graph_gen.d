module graph_gen;

import types;

@nogc nothrow:

/// 1) Multi-stage capacitated transshipment network (6 layers, dense forward + cross-layer bypasses)
/// Guarantees feasibility by routing known feasible flow paths first and adding competitive market arcs.
void buildLayeredTransshipment(ref SimplexWorkspace ws, ulong seed) {
    Rng rng;
    rng.seed(seed);

    enum int LAYERS = 8;
    enum int PER_LAYER = 96;
    enum int N = LAYERS * PER_LAYER; // 768 nodes

    ws.clear(N);
    ws.strategy = PricingStrategy.BLOCK_SEARCH_SIMD;

    int[PER_LAYER] layerSupply;
    int totalSupply = 0;
    for (int i = 0; i < PER_LAYER; ++i) {
        int s = rng.nextRange(40, 140);
        layerSupply[i] = s;
        ws.setSupply(i, s);
        totalSupply += s;
    }

    // Distribute exact matching demand across sink layer + intermediate regional depots
    int remaining = totalSupply;
    for (int i = 0; i < PER_LAYER - 1; ++i) {
        int share = remaining / (PER_LAYER - i);
        int delta = rng.nextRange(-share / 3, share / 3);
        int d = share + delta;
        if (d < 10) d = 10;
        if (d > remaining - (PER_LAYER - 1 - i) * 5) d = remaining - (PER_LAYER - 1 - i) * 5;
        ws.setSupply((LAYERS - 1) * PER_LAYER + i, -d);
        remaining -= d;
    }
    ws.setSupply((LAYERS - 1) * PER_LAYER + (PER_LAYER - 1), -remaining);

    // Backbone feasible pipeline + lateral redistribution arcs inside each layer
    for (int l = 0; l < LAYERS - 1; ++l) {
        int baseU = l * PER_LAYER;
        int baseV = (l + 1) * PER_LAYER;
        for (int i = 0; i < PER_LAYER; ++i) {
            int u = baseU + i;
            // Guaranteed feasible corridor arc
            ws.addArc(u, baseV + i, 0, 260, rng.nextRange(18, 95));
            // 6 fan-out arcs to next layer with varying capacities and costs
            for (int k = 1; k <= 6; ++k) {
                int j = (i + k * 7 + rng.nextRange(0, 11)) % PER_LAYER;
                if (j == i) j = (j + 1) % PER_LAYER;
                int lo = (k == 1 && (i & 3) == 0) ? rng.nextRange(1, 5) : 0;
                int hi = lo + rng.nextRange(35, 130);
                int c = rng.nextRange(8, 120);
                ws.addArc(u, baseV + j, lo, hi, c);
            }
            // Express skip-layer arcs (2 hops forward)
            if (l + 2 < LAYERS && (i & 1) == 0) {
                int j = (i + rng.nextRange(0, 15)) % PER_LAYER;
                ws.addArc(u, (l + 2) * PER_LAYER + j, 0, rng.nextRange(40, 110), rng.nextRange(35, 165));
            }
        }
        // Lateral transshipment ring inside intermediate layers (can carry negative-cost rebates)
        if (l > 0) {
            for (int i = 0; i < PER_LAYER; ++i) {
                int u = baseU + i;
                int v = baseU + ((i + 1) % PER_LAYER);
                ws.addArc(u, v, 0, 180, rng.nextRange(4, 28));
                ws.addArc(v, u, 0, 180, rng.nextRange(4, 28));
            }
        }
    }

    // Add sink-layer balancing ring so any demand distribution is feasible
    int sinkBase = (LAYERS - 1) * PER_LAYER;
    for (int i = 0; i < PER_LAYER; ++i) {
        int u = sinkBase + i;
        int v = sinkBase + ((i + 1) % PER_LAYER);
        ws.addArc(u, v, 0, 1200, rng.nextRange(15, 40));
        ws.addArc(v, u, 0, 1200, rng.nextRange(15, 40));
    }
}

/// 2) 2D Grid Circulation + Express Highway Network (20x20 = 400 nodes, ~3200 arcs)
void buildGridCirculation(ref SimplexWorkspace ws, ulong seed) {
    Rng rng;
    rng.seed(seed);

    enum int G = 28;
    enum int N = G * G; // 784 nodes
    ws.clear(N);
    ws.strategy = PricingStrategy.CANDIDATE_LIST_SIMD;

    // 4-connected bidirectional grid with varied capacities and spatial cost gradients
    for (int y = 0; y < G; ++y) {
        for (int x = 0; x < G; ++x) {
            int u = y * G + x;
            if (x + 1 < G) {
                int v = y * G + (x + 1);
                int baseC = 10 + ((x * 3 + y * 5) & 31);
                ws.addArc(u, v, 0, rng.nextRange(180, 420), baseC + rng.nextRange(0, 45));
                ws.addArc(v, u, 0, rng.nextRange(180, 420), baseC + rng.nextRange(0, 45));
            }
            if (y + 1 < G) {
                int v = (y + 1) * G + x;
                int baseC = 12 + ((x * 7 + y * 2) & 31);
                ws.addArc(u, v, 0, rng.nextRange(180, 420), baseC + rng.nextRange(0, 45));
                ws.addArc(v, u, 0, rng.nextRange(180, 420), baseC + rng.nextRange(0, 45));
            }
            // Diagonal arterial roads on even cells
            if (x + 1 < G && y + 1 < G && ((x + y) & 1) == 0) {
                int v = (y + 1) * G + (x + 1);
                ws.addArc(u, v, 0, rng.nextRange(110, 260), rng.nextRange(15, 70));
                ws.addArc(v, u, 0, rng.nextRange(110, 260), rng.nextRange(15, 70));
            }
        }
    }

    // Long-range express arcs (some with negative cost to trigger negative-cycle cancellation)
    for (int k = 0; k < 840; ++k) {
        int u = rng.nextRange(0, N - 1);
        int v = rng.nextRange(0, N - 1);
        if (u == v) continue;
        int c = (k % 17 == 0) ? -rng.nextRange(5, 35) : rng.nextRange(20, 110);
        ws.addArc(u, v, 0, rng.nextRange(25, 110), c);
    }

    // Multi-zone supply clusters (top-left & bottom-left) feeding demand clusters (right side)
    int totalS = 0;
    for (int y = 0; y < G; ++y) {
        for (int x = 0; x < 4; ++x) {
            int s = rng.nextRange(25, 75);
            ws.setSupply(y * G + x, s);
            totalS += s;
        }
    }
    int numSinks = G * 4;
    int rem = totalS;
    int idx = 0;
    for (int y = 0; y < G; ++y) {
        for (int x = G - 4; x < G; ++x) {
            int left = numSinks - idx;
            int d = (left == 1) ? rem : (rem / left + rng.nextRange(-10, 10));
            if (d < 5) d = 5;
            if (d > rem - (left - 1) * 5) d = rem - (left - 1) * 5;
            ws.setSupply(y * G + x, -d);
            rem -= d;
            idx++;
        }
    }
}

/// 3) Hub-and-Spoke Multi-Tier Supply Chain with Lower-Bound Contracts & Rebates (320 nodes)
void buildHubAndSpokeSupplyChain(ref SimplexWorkspace ws, ulong seed) {
    Rng rng;
    rng.seed(seed);

    enum int FACTORIES = 80;
    enum int REG_HUBS = 64;
    enum int CROSS_DOCKS = 80;
    enum int RETAILERS = 400;
    enum int N = FACTORIES + REG_HUBS + CROSS_DOCKS + RETAILERS; // 624 nodes

    enum int HUB_OFF = FACTORIES;
    enum int DOCK_OFF = HUB_OFF + REG_HUBS;
    enum int RET_OFF = DOCK_OFF + CROSS_DOCKS;

    ws.clear(N);
    ws.strategy = PricingStrategy.BLOCK_SEARCH_SIMD;

    int totalDemand = 0;
    for (int r = 0; r < RETAILERS; ++r) {
        int d = rng.nextRange(15, 65);
        ws.setSupply(RET_OFF + r, -d);
        totalDemand += d;
    }

    int rem = totalDemand;
    for (int f = 0; f < FACTORIES; ++f) {
        int left = FACTORIES - f;
        int s = (left == 1) ? rem : (rem / left + rng.nextRange(-35, 35));
        if (s < 40) s = 40;
        if (s > rem - (left - 1) * 40) s = rem - (left - 1) * 40;
        ws.setSupply(f, s);
        rem -= s;
    }

    // Factories -> Regional Hubs (some with minimum volume contract lower bounds)
    for (int f = 0; f < FACTORIES; ++f) {
        for (int k = 0; k < 7; ++k) {
            int h = (f * 3 + k * 5 + rng.nextRange(0, 3)) % REG_HUBS;
            int lo = (k == 0) ? rng.nextRange(5, 15) : 0;
            int hi = lo + rng.nextRange(120, 380);
            int c = rng.nextRange(15, 85);
            ws.addArc(f, HUB_OFF + h, lo, hi, c);
        }
    }

    // Inter-hub trunk lines (bidirectional high-capacity rail corridors)
    for (int h = 0; h < REG_HUBS; ++h) {
        int h2 = (h + 1) % REG_HUBS;
        int h3 = (h + 7) % REG_HUBS;
        ws.addArc(HUB_OFF + h, HUB_OFF + h2, 0, 1800, rng.nextRange(6, 22));
        ws.addArc(HUB_OFF + h2, HUB_OFF + h, 0, 1800, rng.nextRange(6, 22));
        ws.addArc(HUB_OFF + h, HUB_OFF + h3, 0, 1200, rng.nextRange(10, 32));
    }

    // Regional Hubs -> Cross-Docks
    for (int h = 0; h < REG_HUBS; ++h) {
        for (int k = 0; k < 9; ++k) {
            int d = (h * 5 + k * 4 + rng.nextRange(0, 3)) % CROSS_DOCKS;
            ws.addArc(HUB_OFF + h, DOCK_OFF + d, 0, rng.nextRange(200, 650), rng.nextRange(12, 68));
        }
    }

    // Cross-Dock balancing ring
    for (int d = 0; d < CROSS_DOCKS; ++d) {
        int d2 = (d + 1) % CROSS_DOCKS;
        ws.addArc(DOCK_OFF + d, DOCK_OFF + d2, 0, 1500, rng.nextRange(8, 25));
        ws.addArc(DOCK_OFF + d2, DOCK_OFF + d, 0, 1500, rng.nextRange(8, 25));
    }

    // Cross-Docks -> Retailers (plus direct factory-to-retailer express lanes)
    for (int r = 0; r < RETAILERS; ++r) {
        for (int k = 0; k < 5; ++k) {
            int d = (r + k * 7 + rng.nextRange(0, 4)) % CROSS_DOCKS;
            ws.addArc(DOCK_OFF + d, RET_OFF + r, 0, rng.nextRange(60, 180), rng.nextRange(10, 90));
        }
        // Direct express option (higher cost or rebate)
        int f = (r * 3 + rng.nextRange(0, 7)) % FACTORIES;
        int c = (r % 19 == 0) ? rng.nextRange(5, 25) : rng.nextRange(75, 175);
        ws.addArc(f, RET_OFF + r, 0, rng.nextRange(20, 60), c);
    }
}

/// 4) Dense Capacitated Bipartite Assignment + Transshipment Hybrid (300 nodes, ~3900 arcs)
void buildDenseHybridTransport(ref SimplexWorkspace ws, ulong seed) {
    Rng rng;
    rng.seed(seed);

    enum int SOURCES = 240;
    enum int TRANSIT = 120;
    enum int SINKS = 240;
    enum int N = SOURCES + TRANSIT + SINKS; // 600 nodes
    ws.clear(N);
    ws.strategy = PricingStrategy.CANDIDATE_LIST_SIMD;

    int total = 0;
    for (int i = 0; i < SOURCES; ++i) {
        int s = rng.nextRange(30, 90);
        ws.setSupply(i, s);
        total += s;
    }
    int rem = total;
    for (int j = 0; j < SINKS; ++j) {
        int left = SINKS - j;
        int d = (left == 1) ? rem : (rem / left + rng.nextRange(-15, 15));
        if (d < 10) d = 10;
        if (d > rem - (left - 1) * 10) d = rem - (left - 1) * 10;
        ws.setSupply(SOURCES + TRANSIT + j, -d);
        rem -= d;
    }

    // Direct source -> sink dense bipartite arcs (14 per source = 1680 arcs)
    for (int i = 0; i < SOURCES; ++i) {
        for (int k = 0; k < 14; ++k) {
            int j = (i * 5 + k * 9 + rng.nextRange(0, 6)) % SINKS;
            ws.addArc(i, SOURCES + TRANSIT + j, 0, rng.nextRange(20, 75), rng.nextRange(25, 220));
        }
        // Source -> Transit (8 per source = 960 arcs)
        for (int k = 0; k < 8; ++k) {
            int t = (i * 3 + k * 7 + rng.nextRange(0, 4)) % TRANSIT;
            ws.addArc(i, SOURCES + t, 0, rng.nextRange(40, 120), rng.nextRange(8, 85));
        }
    }

    // Transit internal mesh + Transit -> Sink (18 per transit = 1080 arcs)
    for (int t = 0; t < TRANSIT; ++t) {
        int t2 = (t + 1) % TRANSIT;
        ws.addArc(SOURCES + t, SOURCES + t2, 0, 800, rng.nextRange(3, 18));
        ws.addArc(SOURCES + t2, SOURCES + t, 0, 800, rng.nextRange(3, 18));
        for (int k = 0; k < 18; ++k) {
            int j = (t * 7 + k * 5 + rng.nextRange(0, 5)) % SINKS;
            ws.addArc(SOURCES + t, SOURCES + TRANSIT + j, 0, rng.nextRange(35, 110), rng.nextRange(8, 90));
        }
    }
}
