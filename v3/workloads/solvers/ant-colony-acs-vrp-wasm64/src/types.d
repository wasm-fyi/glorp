module types;

@nogc nothrow:

enum int MAX_NODES = 68;     // up to 4 depots + 64 customers (padded for SIMD)
enum int STRIDE = 68;
enum int CAND_K = 14;
enum int MAX_ROUTES = 24;
enum int MAX_ROUTE_LEN = 36;

struct MDVRPInstance {
    int id;
    int numDepots;      // nodes [0 .. numDepots-1] are depots
    int numCustomers;   // nodes [numDepots .. numNodes-1] are customers
    int numNodes;
    int capacity;
    float[MAX_NODES] x;
    float[MAX_NODES] y;
    int[MAX_NODES] demand;
}

struct Route {
    int depot;
    int len;            // number of customer stops (not including depot)
    int load;
    int[MAX_ROUTE_LEN] stops;
    float cost;
}

struct AntSolution {
    int numRoutes;
    Route[MAX_ROUTES] routes;
    float totalCost;
}

struct ACSWorkspace {
    MDVRPInstance inst;
    float[MAX_NODES * STRIDE] dist;
    float[MAX_NODES * STRIDE] etaBeta;   // (1 / dist)^beta
    float[MAX_NODES * STRIDE] tau;       // pheromone matrix
    int[MAX_NODES * CAND_K] candList;    // nearest CAND_K customers per node
    int[MAX_NODES] candCount;
    int[MAX_NODES] nearestDepot;

    AntSolution bestSol;
    AntSolution curSol;
    ubyte[MAX_NODES] visited;
    float[CAND_K] candWeights;

    float tau0;
    uint improvements;
    uint twoOptSwaps;
    uint relocateMoves;
}
