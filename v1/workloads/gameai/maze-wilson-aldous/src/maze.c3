module maze;

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

const int MAX_DIM = 48;
const int MAX_CELLS = MAX_DIM * MAX_DIM;

// Direction bitmasks: 0=N(y-1), 1=E(x+1), 2=S(y+1), 3=W(x-1)
const char DIR_N = 1;
const char DIR_E = 2;
const char DIR_S = 4;
const char DIR_W = 8;

struct MazeGrid {
    int width;
    int height;
    char[MAX_CELLS] walls;     // bitmask of open passages
    char[MAX_CELLS] next_dir;  // loop-erased walk direction pointer (0..3, 255=unset)
    char[MAX_CELLS] in_tree;   // 1 if cell is part of spanning tree
}

struct MazeStats {
    int visited;
    int undirected_edges;
    int diameter;
    int dead_ends;
    int junctions;
    bool valid_tree;
}

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv1a_mix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn int dir_dx(int d) {
    switch (d) {
        case 1: return 1;
        case 3: return -1;
        default: return 0;
    }
}

fn int dir_dy(int d) {
    switch (d) {
        case 0: return -1;
        case 2: return 1;
        default: return 0;
    }
}

fn char dir_mask(int d) {
    return (char)(1 << d);
}

fn char opp_mask(int d) {
    return (char)(1 << ((d + 2) & 3));
}

fn void maze_init(MazeGrid* g, int w, int h) {
    g.width = w;
    g.height = h;
    int n = w * h;
    for (int i = 0; i < n; i++) {
        g.walls[i] = 0;
        g.next_dir[i] = 255;
        g.in_tree[i] = 0;
    }
}

fn void carve_edge(MazeGrid* g, int x, int y, int d) {
    int nx = x + dir_dx(d);
    int ny = y + dir_dy(d);
    int idx = y * g.width + x;
    int nidx = ny * g.width + nx;
    g.walls[idx] |= dir_mask(d);
    g.walls[nidx] |= opp_mask(d);
}

// Uniform Spanning Tree via Wilson's Loop-Erased Random Walk.
fn void generate_wilson(MazeGrid* g, ulong seed) {
    maze_init(g, g.width, g.height);
    int w = g.width;
    int h = g.height;
    int total = w * h;
    ulong rng = seed;

    // Seed root at center cell
    int root = (h / 2) * w + (w / 2);
    g.in_tree[root] = 1;
    int remaining = total - 1;

    for (int start = 0; start < total && remaining > 0; start++) {
        if (g.in_tree[start] != 0) continue;

        // 1. Perform random walk from `start` until hitting the tree;
        //    overwriting next_dir[cur] erases loops automatically.
        int cur = start;
        while (g.in_tree[cur] == 0) {
            int cx = cur % w;
            int cy = cur / w;
            int[4] valid_dirs;
            int vc = 0;
            for (int d = 0; d < 4; d++) {
                int nx = cx + dir_dx(d);
                int ny = cy + dir_dy(d);
                if (nx >= 0 && nx < w && ny >= 0 && ny < h) {
                    valid_dirs[vc++] = d;
                }
            }
            int pick = valid_dirs[(int)(splitmix64(&rng) % (ulong)vc)];
            g.next_dir[cur] = (char)pick;
            cur = (cy + dir_dy(pick)) * w + (cx + dir_dx(pick));
        }

        // 2. Trace loop-free path from `start` to tree, carving passages.
        cur = start;
        while (g.in_tree[cur] == 0) {
            int d = (int)g.next_dir[cur];
            int cx = cur % w;
            int cy = cur / w;
            carve_edge(g, cx, cy, d);
            g.in_tree[cur] = 1;
            remaining--;
            cur = (cy + dir_dy(d)) * w + (cx + dir_dx(d));
        }
    }
}

// Uniform Spanning Tree via Aldous-Broder random walk (for small/medium KAT cross-check).
fn void generate_aldous_broder(MazeGrid* g, ulong seed) {
    maze_init(g, g.width, g.height);
    int w = g.width;
    int h = g.height;
    int total = w * h;
    ulong rng = seed;

    int cur = 0;
    g.in_tree[cur] = 1;
    int remaining = total - 1;

    while (remaining > 0) {
        int cx = cur % w;
        int cy = cur / w;
        int[4] valid_dirs;
        int vc = 0;
        for (int d = 0; d < 4; d++) {
            int nx = cx + dir_dx(d);
            int ny = cy + dir_dy(d);
            if (nx >= 0 && nx < w && ny >= 0 && ny < h) {
                valid_dirs[vc++] = d;
            }
        }
        int pick = valid_dirs[(int)(splitmix64(&rng) % (ulong)vc)];
        int nidx = (cy + dir_dy(pick)) * w + (cx + dir_dx(pick));
        if (g.in_tree[nidx] == 0) {
            carve_edge(g, cx, cy, pick);
            g.in_tree[nidx] = 1;
            remaining--;
        }
        cur = nidx;
    }
}

int[MAX_CELLS] bfs_dist;
int[MAX_CELLS] bfs_queue;

fn int bfs_farthest(MazeGrid* g, int start, int* out_visited) {
    int n = g.width * g.height;
    for (int i = 0; i < n; i++) {
        bfs_dist[i] = -1;
    }
    int head = 0;
    int tail = 0;
    bfs_dist[start] = 0;
    bfs_queue[tail++] = start;

    int farthest = start;
    int max_d = 0;

    while (head < tail) {
        int u = bfs_queue[head++];
        int ud = bfs_dist[u];
        if (ud > max_d) {
            max_d = ud;
            farthest = u;
        }
        int ux = u % g.width;
        int uy = u / g.width;
        char wmask = g.walls[u];

        for (int d = 0; d < 4; d++) {
            if ((wmask & dir_mask(d)) != 0) {
                int v = (uy + dir_dy(d)) * g.width + (ux + dir_dx(d));
                if (bfs_dist[v] == -1) {
                    bfs_dist[v] = ud + 1;
                    bfs_queue[tail++] = v;
                }
            }
        }
    }

    if (out_visited != null) {
        *out_visited = tail;
    }
    return farthest;
}

fn MazeStats analyze_maze(MazeGrid* g) {
    MazeStats st;
    int n = g.width * g.height;
    int deg_sum = 0;
    st.dead_ends = 0;
    st.junctions = 0;

    for (int i = 0; i < n; i++) {
        char m = g.walls[i];
        int deg = ((m & 1) != 0 ? 1 : 0)
                + ((m & 2) != 0 ? 1 : 0)
                + ((m & 4) != 0 ? 1 : 0)
                + ((m & 8) != 0 ? 1 : 0);
        deg_sum += deg;
        if (deg == 1) st.dead_ends++;
        if (deg >= 3) st.junctions++;
    }
    st.undirected_edges = deg_sum / 2;

    int visited = 0;
    int end_a = bfs_farthest(g, 0, &visited);
    int visited2 = 0;
    int end_b = bfs_farthest(g, end_a, &visited2);

    st.visited = visited;
    st.diameter = bfs_dist[end_b];
    st.valid_tree = (visited == n) && ((deg_sum & 1) == 0) && (st.undirected_edges == n - 1);
    return st;
}
