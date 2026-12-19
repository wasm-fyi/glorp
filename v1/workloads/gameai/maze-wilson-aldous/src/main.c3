module main;
import maze;

MazeGrid g_grid;

fn ulong hash_maze(ulong h, MazeGrid* g, MazeStats st) {
    h = maze::fnv1a_mix(h, (ulong)st.visited);
    h = maze::fnv1a_mix(h, (ulong)st.undirected_edges);
    h = maze::fnv1a_mix(h, (ulong)st.diameter);
    h = maze::fnv1a_mix(h, (ulong)st.dead_ends);
    h = maze::fnv1a_mix(h, (ulong)st.junctions);

    int n = g.width * g.height;
    ulong pack = 0;
    for (int i = 0; i < n; i++) {
        pack = (pack << 4) | (ulong)(g.walls[i] & 0xF);
        if ((i & 15) == 15) {
            h = maze::fnv1a_mix(h, pack);
            pack = 0;
        }
    }
    if (pack != 0) {
        h = maze::fnv1a_mix(h, pack);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong checksum = 14695981039346656037;

    // 1. KAT: Aldous-Broder 12x12 uniform spanning tree verification
    g_grid.width = 12;
    g_grid.height = 12;
    maze::generate_aldous_broder(&g_grid, 0x1122334455667788);
    MazeStats ab_st = maze::analyze_maze(&g_grid);
    if (!ab_st.valid_tree || ab_st.diameter < 12) {
        return 0xDEAD0001;
    }
    checksum = hash_maze(checksum, &g_grid, ab_st);

    // 2. Wilson loop-erased random walk across 16x16, 32x32, and 48x48 grids (3 seeds each)
    int[3] dims = { 16, 32, 48 };
    ulong[3] seeds = { 0x9e3779b97f4a7c15, 0xbf58476d1ce4e5b9, 0x94d049bb133111eb };

    for (int di = 0; di < 3; di++) {
        int dim = dims[di];
        for (int si = 0; si < 3; si++) {
            g_grid.width = dim;
            g_grid.height = dim;
            maze::generate_wilson(&g_grid, seeds[si] ^ (ulong)(di * 1315423911));
            MazeStats st = maze::analyze_maze(&g_grid);
            if (!st.valid_tree || st.diameter < dim) {
                return 0xDEAD0002;
            }
            checksum = hash_maze(checksum, &g_grid, st);
        }
    }

    return checksum;
}
