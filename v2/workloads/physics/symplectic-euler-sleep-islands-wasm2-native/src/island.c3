module island;

const uint MAX_BODIES = 96;
const uint MAX_EDGES = 1024;
const uint ENERGY_RING_LEN = 8;

struct EnergyRing {
    double[ENERGY_RING_LEN] samples;
    uint cursor;
    double sum;
    uint calm_frames;
}

fn void EnergyRing.init(&self, double initial_e) {
    self.cursor = 0;
    self.sum = initial_e * (double)ENERGY_RING_LEN;
    for (uint i = 0; i < ENERGY_RING_LEN; i++) {
        self.samples[i] = initial_e;
    }
    self.calm_frames = 0;
}

fn double EnergyRing.push(&self, double e, double sleep_thresh) {
    self.sum -= self.samples[self.cursor];
    self.samples[self.cursor] = e;
    self.sum += e;
    self.cursor = (self.cursor + 1) & (ENERGY_RING_LEN - 1);
    double avg = self.sum / (double)ENERGY_RING_LEN;
    if (avg < sleep_thresh) {
        self.calm_frames++;
    } else {
        self.calm_frames = 0;
    }
    return avg;
}

struct AdjEdge {
    int to;
    int next;
}

struct IslandGraph {
    uint num_bodies;
    int[MAX_BODIES] uf_parent;
    uint[MAX_BODIES] uf_rank;

    int[MAX_BODIES] adj_head;
    AdjEdge[MAX_EDGES] edges;
    uint num_edges;

    bool[MAX_BODIES] visited;
    int[MAX_BODIES] dfs_stack;
    int[MAX_BODIES] island_members;
}

fn void IslandGraph.reset(&self, uint n) {
    self.num_bodies = n;
    self.num_edges = 0;
    for (uint i = 0; i < n; i++) {
        self.uf_parent[i] = (int)i;
        self.uf_rank[i] = 0;
        self.adj_head[i] = -1;
        self.visited[i] = false;
    }
}

fn int IslandGraph.uf_find(&self, int x) {
    int root = x;
    while (self.uf_parent[root] != root) {
        root = self.uf_parent[root];
    }
    int cur = x;
    while (cur != root) {
        int nxt = self.uf_parent[cur];
        self.uf_parent[cur] = root;
        cur = nxt;
    }
    return root;
}

fn void IslandGraph.uf_union(&self, int a, int b) {
    int ra = self.uf_find(a);
    int rb = self.uf_find(b);
    if (ra == rb) return;
    if (self.uf_rank[ra] < self.uf_rank[rb]) {
        self.uf_parent[ra] = rb;
    } else if (self.uf_rank[ra] > self.uf_rank[rb]) {
        self.uf_parent[rb] = ra;
    } else {
        self.uf_parent[rb] = ra;
        self.uf_rank[ra]++;
    }
}

fn void IslandGraph.add_contact_edge(&self, int a, int b) {
    if (a < 0 || b < 0 || a == b) return;
    if (self.num_edges + 2 > MAX_EDGES) return;

    self.uf_union(a, b);

    uint e0 = self.num_edges++;
    self.edges[e0] = { .to = b, .next = self.adj_head[a] };
    self.adj_head[a] = (int)e0;

    uint e1 = self.num_edges++;
    self.edges[e1] = { .to = a, .next = self.adj_head[b] };
    self.adj_head[b] = (int)e1;
}

// Iterative DFS collecting one connected island component starting at seed
fn uint IslandGraph.dfs_collect(&self, int seed) {
    if (self.visited[seed]) return 0;

    uint sp = 0;
    uint count = 0;
    self.visited[seed] = true;
    self.dfs_stack[sp++] = seed;

    while (sp > 0) {
        int u = self.dfs_stack[--sp];
        self.island_members[count++] = u;

        int e = self.adj_head[u];
        while (e != -1) {
            int v = self.edges[e].to;
            if (!self.visited[v]) {
                self.visited[v] = true;
                self.dfs_stack[sp++] = v;
            }
            e = self.edges[e].next;
        }
    }
    return count;
}
