module types;

nothrow @nogc:

enum size_t MAX_NODES     = 16384;
enum size_t MAX_ROUTES    = 8192;
enum size_t MAX_NEXT_HOPS = 256;

struct NextHopInfo {
    uint   gateway;
    ushort if_index;
    ushort metric;
    uint   asn;
    uint   ecmp_group;
    ubyte  flags;
    ubyte  weight;
}

struct RouteLeaf {
    uint  prefix;
    ubyte prefix_len;
    uint  nh_idx;
    uint  hit_count;
    bool  active;
}

struct TrieNode {
    uint  prefix;
    ubyte bit_len;
    int   left;
    int   right;
    int   parent;
    int   route_idx;
    bool  active;
}

struct FibTable {
    NextHopInfo[MAX_NEXT_HOPS] nexthops;
    uint nh_count;

    RouteLeaf[MAX_ROUTES] routes;
    int[MAX_ROUTES] free_routes;
    int free_route_top;
    uint active_routes;

    TrieNode[MAX_NODES] nodes;
    int[MAX_NODES] free_nodes;
    int free_node_top;
    uint active_nodes;

    int root;
    uint insert_ops;
    uint remove_ops;
    uint lookup_ops;
}

void fib_reset(FibTable* fib) {
    fib.nh_count = 0;
    fib.active_routes = 0;
    fib.active_nodes = 0;
    fib.root = -1;
    fib.insert_ops = 0;
    fib.remove_ops = 0;
    fib.lookup_ops = 0;

    fib.free_route_top = cast(int)MAX_ROUTES;
    for (int i = 0; i < cast(int)MAX_ROUTES; i++) {
        fib.routes[i].active = false;
        fib.routes[i].hit_count = 0;
        fib.free_routes[i] = cast(int)MAX_ROUTES - 1 - i;
    }

    fib.free_node_top = cast(int)MAX_NODES;
    for (int i = 0; i < cast(int)MAX_NODES; i++) {
        fib.nodes[i].active = false;
        fib.nodes[i].left = -1;
        fib.nodes[i].right = -1;
        fib.nodes[i].parent = -1;
        fib.nodes[i].route_idx = -1;
        fib.free_nodes[i] = cast(int)MAX_NODES - 1 - i;
    }
}

uint fib_add_nexthop(FibTable* fib, NextHopInfo nh) {
    if (fib.nh_count >= MAX_NEXT_HOPS) return 0;
    uint idx = fib.nh_count++;
    fib.nexthops[idx] = nh;
    return idx;
}

int fib_alloc_node(FibTable* fib) {
    if (fib.free_node_top <= 0) return -1;
    int idx = fib.free_nodes[--fib.free_node_top];
    fib.nodes[idx].prefix = 0;
    fib.nodes[idx].bit_len = 0;
    fib.nodes[idx].left = -1;
    fib.nodes[idx].right = -1;
    fib.nodes[idx].parent = -1;
    fib.nodes[idx].route_idx = -1;
    fib.nodes[idx].active = true;
    fib.active_nodes++;
    return idx;
}

void fib_free_node(FibTable* fib, int idx) {
    if (idx < 0 || idx >= cast(int)MAX_NODES) return;
    if (!fib.nodes[idx].active) return;
    fib.nodes[idx].active = false;
    fib.nodes[idx].left = -1;
    fib.nodes[idx].right = -1;
    fib.nodes[idx].parent = -1;
    fib.nodes[idx].route_idx = -1;
    fib.free_nodes[fib.free_node_top++] = idx;
    fib.active_nodes--;
}

int fib_alloc_route(FibTable* fib, uint prefix, ubyte prefix_len, uint nh_idx) {
    if (fib.free_route_top <= 0) return -1;
    int idx = fib.free_routes[--fib.free_route_top];
    fib.routes[idx].prefix = prefix;
    fib.routes[idx].prefix_len = prefix_len;
    fib.routes[idx].nh_idx = nh_idx;
    fib.routes[idx].hit_count = 0;
    fib.routes[idx].active = true;
    fib.active_routes++;
    return idx;
}

void fib_free_route(FibTable* fib, int idx) {
    if (idx < 0 || idx >= cast(int)MAX_ROUTES) return;
    if (!fib.routes[idx].active) return;
    fib.routes[idx].active = false;
    fib.free_routes[fib.free_route_top++] = idx;
    fib.active_routes--;
}
