module node;

extern(C) @nogc nothrow:

enum uint MAX_NODES = 2048;
enum uint MAX_EDGES = 8;
enum uint INVALID_NODE = 0xFFFF_FFFFU;

enum ubyte COLOR_BLACK  = 0;
enum ubyte COLOR_GRAY   = 1;
enum ubyte COLOR_WHITE  = 2;
enum ubyte COLOR_PURPLE = 3;

struct ActorNode {
    uint rc;
    ubyte color;
    ubyte buffered;
    ubyte active;
    ubyte kind;
    uint payload;
    uint edgeCount;
    uint[MAX_EDGES] edges;
    uint nextFree;
}

struct NodePool {
    ActorNode[MAX_NODES] nodes;
    uint freeHead;
    uint liveCount;
    uint totalAllocs;
    uint totalFrees;
}

void initPool(NodePool* pool) {
    for (uint i = 0; i < MAX_NODES; i++) {
        pool.nodes[i].rc = 0;
        pool.nodes[i].color = COLOR_BLACK;
        pool.nodes[i].buffered = 0;
        pool.nodes[i].active = 0;
        pool.nodes[i].kind = 0;
        pool.nodes[i].payload = 0;
        pool.nodes[i].edgeCount = 0;
        pool.nodes[i].nextFree = (i + 1 < MAX_NODES) ? (i + 1) : INVALID_NODE;
    }
    pool.freeHead = 0;
    pool.liveCount = 0;
    pool.totalAllocs = 0;
    pool.totalFrees = 0;
}

uint allocNode(NodePool* pool, ubyte kind, uint payload) {
    uint id = pool.freeHead;
    if (id == INVALID_NODE) return INVALID_NODE;
    pool.freeHead = pool.nodes[id].nextFree;
    ActorNode* n = &pool.nodes[id];
    n.rc = 1; // caller holds initial external reference
    n.color = COLOR_BLACK;
    n.buffered = 0;
    n.active = 1;
    n.kind = kind;
    n.payload = payload;
    n.edgeCount = 0;
    n.nextFree = INVALID_NODE;
    pool.liveCount++;
    pool.totalAllocs++;
    return id;
}

void freeNodeRaw(NodePool* pool, uint id) {
    ActorNode* n = &pool.nodes[id];
    if (!n.active) return;
    n.active = 0;
    n.rc = 0;
    n.color = COLOR_BLACK;
    n.buffered = 0;
    n.edgeCount = 0;
    n.nextFree = pool.freeHead;
    pool.freeHead = id;
    pool.liveCount--;
    pool.totalFrees++;
}
