module acs;

import types;
import distance;

@nogc nothrow:

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

float rand01(ref ulong rng) {
    // 24-bit uniform float in [0, 1)
    uint bits = cast(uint)(splitmix64(rng) >> 40);
    return cast(float)bits * (1.0f / 16777216.0f);
}

/// Nearest-neighbor baseline solution used to initialize ACS tau0
void buildNearestNeighborSeed(ref ACSWorkspace ws) {
    int n = ws.inst.numNodes;
    int nd = ws.inst.numDepots;
    for (int i = 0; i < n; ++i) ws.visited[i] = 0;

    ws.bestSol.numRoutes = 0;
    ws.bestSol.totalCost = 0.0f;
    int remaining = ws.inst.numCustomers;
    int depotCursor = 0;

    while (remaining > 0 && ws.bestSol.numRoutes < MAX_ROUTES) {
        // Pick an unvisited customer closest to its nearest depot as route seed
        int seedC = -1;
        float bestSeedD = 1e30f;
        int chosenDepot = depotCursor % nd;
        for (int c = nd; c < n; ++c) {
            if (!ws.visited[c]) {
                int d = ws.nearestDepot[c];
                float dd = ws.dist[d * STRIDE + c];
                if (dd < bestSeedD) {
                    bestSeedD = dd;
                    seedC = c;
                    chosenDepot = d;
                }
            }
        }
        if (seedC < 0) break;

        Route* r = &ws.bestSol.routes[ws.bestSol.numRoutes++];
        r.depot = chosenDepot;
        r.len = 0;
        r.load = 0;
        int cur = chosenDepot;

        while (r.len < MAX_ROUTE_LEN) {
            int nextC = -1;
            float bestD = 1e30f;
            int rowOff = cur * STRIDE;
            for (int c = nd; c < n; ++c) {
                if (!ws.visited[c] && r.load + ws.inst.demand[c] <= ws.inst.capacity) {
                    float dd = ws.dist[rowOff + c];
                    if (dd < bestD) {
                        bestD = dd;
                        nextC = c;
                    }
                }
            }
            if (nextC < 0) break;
            ws.visited[nextC] = 1;
            r.stops[r.len++] = nextC;
            r.load += ws.inst.demand[nextC];
            remaining--;
            cur = nextC;
        }
        r.cost = computeRouteCost(ws, *r);
        ws.bestSol.totalCost += r.cost;
        depotCursor++;
    }
}

/// 2-opt intra-route polish
void twoOptRoute(ref ACSWorkspace ws, ref Route r) {
    if (r.len < 3) return;
    bool improved = true;
    int iter = 0;
    while (improved && iter < 40) {
        improved = false;
        iter++;
        for (int i = 0; i + 1 < r.len; ++i) {
            int prevNode = (i == 0) ? r.depot : r.stops[i - 1];
            int a = r.stops[i];
            for (int j = i + 1; j < r.len; ++j) {
                int b = r.stops[j];
                int nextNode = (j + 1 == r.len) ? r.depot : r.stops[j + 1];
                float before = ws.dist[prevNode * STRIDE + a] + ws.dist[b * STRIDE + nextNode];
                float after = ws.dist[prevNode * STRIDE + b] + ws.dist[a * STRIDE + nextNode];
                if (after + 1e-4f < before) {
                    int l = i;
                    int h = j;
                    while (l < h) {
                        int tmp = r.stops[l];
                        r.stops[l] = r.stops[h];
                        r.stops[h] = tmp;
                        l++;
                        h--;
                    }
                    ws.twoOptSwaps++;
                    improved = true;
                }
            }
        }
    }
    r.cost = computeRouteCost(ws, r);
}

/// Inter-route 1-customer relocate polish across depots/routes
void relocatePolish(ref ACSWorkspace ws, ref AntSolution sol) {
    for (int pass = 0; pass < 2; ++pass) {
        bool moved = false;
        for (int ra = 0; ra < sol.numRoutes; ++ra) {
            Route* a = &sol.routes[ra];
            if (a.len <= 1) continue;
            for (int ia = 0; ia < a.len; ++ia) {
                int cust = a.stops[ia];
                int dem = ws.inst.demand[cust];
                int prevA = (ia == 0) ? a.depot : a.stops[ia - 1];
                int nextA = (ia + 1 == a.len) ? a.depot : a.stops[ia + 1];
                float remDelta = ws.dist[prevA * STRIDE + nextA]
                    - ws.dist[prevA * STRIDE + cust]
                    - ws.dist[cust * STRIDE + nextA];

                int bestRb = -1;
                int bestPos = -1;
                float bestTotalDelta = -1e-3f;

                for (int rb = 0; rb < sol.numRoutes; ++rb) {
                    if (rb == ra) continue;
                    Route* b = &sol.routes[rb];
                    if (b.len >= MAX_ROUTE_LEN) continue;
                    if (b.load + dem > ws.inst.capacity) continue;

                    for (int pos = 0; pos <= b.len; ++pos) {
                        int prevB = (pos == 0) ? b.depot : b.stops[pos - 1];
                        int nextB = (pos == b.len) ? b.depot : b.stops[pos];
                        float insDelta = ws.dist[prevB * STRIDE + cust]
                            + ws.dist[cust * STRIDE + nextB]
                            - ws.dist[prevB * STRIDE + nextB];
                        float tot = remDelta + insDelta;
                        if (tot < bestTotalDelta) {
                            bestTotalDelta = tot;
                            bestRb = rb;
                            bestPos = pos;
                        }
                    }
                }

                if (bestRb >= 0) {
                    Route* b = &sol.routes[bestRb];
                    // Remove cust from a
                    for (int k = ia; k + 1 < a.len; ++k) {
                        a.stops[k] = a.stops[k + 1];
                    }
                    a.len--;
                    a.load -= dem;
                    a.cost = computeRouteCost(ws, *a);

                    // Insert cust into b at bestPos
                    for (int k = b.len; k > bestPos; --k) {
                        b.stops[k] = b.stops[k - 1];
                    }
                    b.stops[bestPos] = cust;
                    b.len++;
                    b.load += dem;
                    b.cost = computeRouteCost(ws, *b);

                    ws.relocateMoves++;
                    moved = true;
                    break;
                }
            }
        }
        if (!moved) break;
    }

    float sum = 0.0f;
    for (int r = 0; r < sol.numRoutes; ++r) {
        twoOptRoute(ws, sol.routes[r]);
        sum += sol.routes[r].cost;
    }
    sol.totalCost = sum;
}

/// ACS local pheromone update on edge (u -> v)
pragma(inline, true)
void localPheromoneUpdate(ref ACSWorkspace ws, int u, int v, float xi) {
    int idx = u * STRIDE + v;
    float t = (1.0f - xi) * ws.tau[idx] + xi * ws.tau0;
    ws.tau[idx] = t;
}

/// Select next feasible customer for an ant using ACS pseudorandom proportional rule + candidate list roulette
int selectNextCustomer(ref ACSWorkspace ws, int cur, int remainingCap, float q0, ref ulong rng) {
    int rowOff = cur * STRIDE;
    int candBase = cur * CAND_K;
    int cc = ws.candCount[cur];

    int feasibleCount = 0;
    int[CAND_K] feasNodes;
    float totalW = 0.0f;
    int bestCand = -1;
    float bestScore = -1.0f;

    for (int k = 0; k < cc; ++k) {
        int c = ws.candList[candBase + k];
        if (!ws.visited[c] && ws.inst.demand[c] <= remainingCap) {
            float w = ws.tau[rowOff + c] * ws.etaBeta[rowOff + c];
            feasNodes[feasibleCount] = c;
            ws.candWeights[feasibleCount] = w;
            feasibleCount++;
            totalW += w;
            if (w > bestScore) {
                bestScore = w;
                bestCand = c;
            }
        }
    }

    if (feasibleCount > 0) {
        float q = rand01(rng);
        if (q <= q0) {
            return bestCand;
        }
        // Roulette wheel over candidate list
        float r = rand01(rng) * totalW;
        float acc = 0.0f;
        for (int i = 0; i < feasibleCount; ++i) {
            acc += ws.candWeights[i];
            if (acc >= r) return feasNodes[i];
        }
        return feasNodes[feasibleCount - 1];
    }

    // Fallback: scan all unvisited feasible customers outside candidate list
    int n = ws.inst.numNodes;
    int nd = ws.inst.numDepots;
    int fallbackBest = -1;
    float fallbackScore = -1.0f;
    for (int c = nd; c < n; ++c) {
        if (!ws.visited[c] && ws.inst.demand[c] <= remainingCap) {
            float w = ws.tau[rowOff + c] * ws.etaBeta[rowOff + c];
            if (w > fallbackScore) {
                fallbackScore = w;
                fallbackBest = c;
            }
        }
    }
    return fallbackBest;
}

void constructAntSolution(ref ACSWorkspace ws, int startDepotOffset, float q0, float xi, ref ulong rng) {
    int n = ws.inst.numNodes;
    int nd = ws.inst.numDepots;
    for (int i = 0; i < n; ++i) ws.visited[i] = 0;

    ws.curSol.numRoutes = 0;
    ws.curSol.totalCost = 0.0f;
    int remaining = ws.inst.numCustomers;
    int step = 0;

    while (remaining > 0 && ws.curSol.numRoutes < MAX_ROUTES) {
        int depot = (startDepotOffset + step) % nd;
        // Pick first unvisited customer matching this depot if possible, else any unvisited
        int firstC = -1;
        float bestScore = -1.0f;
        int dRow = depot * STRIDE;
        for (int c = nd; c < n; ++c) {
            if (!ws.visited[c]) {
                float bonus = (ws.nearestDepot[c] == depot) ? 1.8f : 0.4f;
                float w = bonus * ws.tau[dRow + c] * ws.etaBeta[dRow + c];
                if (w > bestScore) {
                    bestScore = w;
                    firstC = c;
                }
            }
        }
        if (firstC < 0) break;

        // With exploration probability, pick among top unvisited customers near this depot
        if (rand01(rng) > q0) {
            int cc = ws.candCount[depot];
            for (int k = 0; k < cc; ++k) {
                int c = ws.candList[depot * CAND_K + k];
                if (!ws.visited[c] && (rand01(rng) < 0.35f)) {
                    firstC = c;
                    break;
                }
            }
        }

        Route* r = &ws.curSol.routes[ws.curSol.numRoutes++];
        r.depot = depot;
        r.len = 0;
        r.load = 0;

        ws.visited[firstC] = 1;
        r.stops[r.len++] = firstC;
        r.load += ws.inst.demand[firstC];
        remaining--;
        localPheromoneUpdate(ws, depot, firstC, xi);

        int cur = firstC;
        while (r.len < MAX_ROUTE_LEN && remaining > 0) {
            int remCap = ws.inst.capacity - r.load;
            int nxt = selectNextCustomer(ws, cur, remCap, q0, rng);
            if (nxt < 0) break;

            // Check if returning to nearest depot and letting another depot route serve `nxt` is much cheaper
            if (ws.nearestDepot[nxt] != depot && ws.dist[cur * STRIDE + depot] + ws.dist[ws.nearestDepot[nxt] * STRIDE + nxt] + 4.0f < ws.dist[cur * STRIDE + nxt]) {
                break;
            }

            ws.visited[nxt] = 1;
            r.stops[r.len++] = nxt;
            r.load += ws.inst.demand[nxt];
            remaining--;
            localPheromoneUpdate(ws, cur, nxt, xi);
            cur = nxt;
        }
        localPheromoneUpdate(ws, cur, depot, xi);
        r.cost = computeRouteCost(ws, *r);
        ws.curSol.totalCost += r.cost;
        step++;
    }

    // If any customer remained due to MAX_ROUTES, assign greedily
    if (remaining > 0) {
        for (int c = nd; c < n; ++c) {
            if (!ws.visited[c]) {
                for (int ri = 0; ri < ws.curSol.numRoutes; ++ri) {
                    Route* r = &ws.curSol.routes[ri];
                    if (r.len < MAX_ROUTE_LEN && r.load + ws.inst.demand[c] <= ws.inst.capacity) {
                        r.stops[r.len++] = c;
                        r.load += ws.inst.demand[c];
                        ws.visited[c] = 1;
                        remaining--;
                        break;
                    }
                }
            }
        }
    }

    for (int ri = 0; ri < ws.curSol.numRoutes; ++ri) {
        twoOptRoute(ws, ws.curSol.routes[ri]);
    }
    relocatePolish(ws, ws.curSol);
}

void globalPheromoneUpdate(ref ACSWorkspace ws, float rho) {
    evaporatePheromonesSimd(ws, 1.0f - rho);
    float deposit = rho / (ws.bestSol.totalCost + 1.0f);
    for (int ri = 0; ri < ws.bestSol.numRoutes; ++ri) {
        Route* r = &ws.bestSol.routes[ri];
        if (r.len == 0) continue;
        int prev = r.depot;
        for (int i = 0; i < r.len; ++i) {
            int cur = r.stops[i];
            ws.tau[prev * STRIDE + cur] += deposit;
            ws.tau[cur * STRIDE + prev] += deposit * 0.5f;
            prev = cur;
        }
        ws.tau[prev * STRIDE + r.depot] += deposit;
    }
}

void runACS(ref ACSWorkspace ws, int numIterations, int numAnts, ulong seed) {
    buildDistanceAndCandidates(ws);
    buildNearestNeighborSeed(ws);
    relocatePolish(ws, ws.bestSol);

    float nnCost = ws.bestSol.totalCost;
    if (nnCost < 1.0f) nnCost = 1.0f;
    ws.tau0 = 1.0f / (cast(float)ws.inst.numNodes * nnCost);

    int total = ws.inst.numNodes * STRIDE;
    for (int i = 0; i < total; ++i) {
        ws.tau[i] = ws.tau0;
    }

    ulong rng = seed;
    enum float Q0 = 0.82f;
    enum float XI = 0.10f;
    enum float RHO = 0.12f;

    for (int it = 0; it < numIterations; ++it) {
        for (int ant = 0; ant < numAnts; ++ant) {
            constructAntSolution(ws, ant + it, Q0, XI, rng);
            // Verify all customers covered before accepting
            bool valid = true;
            int cnt = 0;
            for (int c = ws.inst.numDepots; c < ws.inst.numNodes; ++c) {
                if (!ws.visited[c]) {
                    valid = false;
                    break;
                }
                cnt++;
            }
            if (valid && cnt == ws.inst.numCustomers && ws.curSol.totalCost + 1e-4f < ws.bestSol.totalCost) {
                ws.bestSol = ws.curSol;
                ws.improvements++;
            }
        }
        globalPheromoneUpdate(ws, RHO);
    }
}
