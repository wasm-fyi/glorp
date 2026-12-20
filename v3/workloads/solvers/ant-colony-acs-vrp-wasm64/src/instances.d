module instances;

import types;
import acs;

@nogc nothrow:

void buildClusteredMultiDepot(ref MDVRPInstance inst, int id, int nd, int nc, int cap, ulong seed) {
    inst.id = id;
    inst.numDepots = nd;
    inst.numCustomers = nc;
    inst.numNodes = nd + nc;
    inst.capacity = cap;

    ulong rng = seed;
    // Place depots in a ring around (50, 50)
    float[4] dx = [28.0f, 72.0f, 28.0f, 72.0f];
    float[4] dy = [28.0f, 72.0f, 72.0f, 28.0f];
    if (nd == 3) {
        dx[0] = 25.0f; dy[0] = 30.0f;
        dx[1] = 75.0f; dy[1] = 30.0f;
        dx[2] = 50.0f; dy[2] = 75.0f;
    }

    for (int d = 0; d < nd; ++d) {
        inst.x[d] = dx[d];
        inst.y[d] = dy[d];
        inst.demand[d] = 0;
    }

    for (int i = 0; i < nc; ++i) {
        int node = nd + i;
        int cluster = i % nd;
        float ox = (rand01(rng) - 0.5f) * 38.0f;
        float oy = (rand01(rng) - 0.5f) * 38.0f;
        if ((i % 5) == 0) {
            // Border customers between depots to encourage multi-depot optimization
            ox = (rand01(rng) - 0.5f) * 70.0f;
            oy = (rand01(rng) - 0.5f) * 70.0f;
        }
        inst.x[node] = dx[cluster] + ox;
        inst.y[node] = dy[cluster] + oy;
        inst.demand[node] = 8 + cast(int)(splitmix64(rng) % 19UL);
    }
}
