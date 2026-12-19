module main;

import hilbert2d;
import hilbert3d;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

struct Point3H {
    ulong hkey;
    uint x;
    uint y;
    uint z;
}

private void sort_points_hilbert(Point3H* arr, uint n) {
    for (uint gap = n >> 1; gap > 0; gap >>= 1) {
        for (uint i = gap; i < n; i++) {
            Point3H tmp = arr[i];
            uint j = i;
            while (j >= gap && arr[j - gap].hkey > tmp.hkey) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

private uint abs_diff(uint a, uint b) {
    return a > b ? a - b : b - a;
}

private __gshared HilbertRange[512] g_ranges;
private __gshared Point3H[1024] g_pts3;

ulong benchmark() {
    ulong h = 14695981039346656037UL;

    // 1. Exhaustive 2D Hilbert curve bijectivity & unit-step adjacency check (order=6, 64x64)
    enum uint ORD2 = 6;
    enum uint N2 = 1u << (ORD2 * 2); // 4096
    uint prev_x = 0, prev_y = 0;
    ulong total_morton_jumps = 0;
    for (uint d = 0; d < N2; d++) {
        uint x = 0, y = 0;
        d2xy(ORD2, d, &x, &y);
        ulong d_back = xy2d(ORD2, x, y);
        if (d_back != d) return 0xDEAD0001UL ^ d;
        if (d > 0) {
            uint manh = abs_diff(x, prev_x) + abs_diff(y, prev_y);
            if (manh != 1) return 0xDEAD0002UL ^ d;
        }
        prev_x = x;
        prev_y = y;
        total_morton_jumps += morton2d(x, y);
        if ((d & 15u) == 0) {
            h = fnv1a64_u64(h, (cast(ulong)(x) << 16) | y);
        }
    }
    h = fnv1a64_u64(h, total_morton_jumps);

    // 2. 2D AABB range decomposition into contiguous Hilbert intervals (order=8, 256x256)
    uint[4] rx0 = [19, 44, 100, 12];
    uint[4] ry0 = [27, 88, 115, 190];
    uint[4] rx1 = [93, 159, 211, 240];
    uint[4] ry1 = [114, 177, 238, 229];

    for (uint q = 0; q < 4; q++) {
        uint rc = decompose_rect_to_hilbert_ranges(
            8, rx0[q], ry0[q], rx1[q], ry1[q], &g_ranges[0], 512
        );
        ulong covered_cells = 0;
        for (uint i = 0; i < rc; i++) {
            covered_cells += (g_ranges[i].hi - g_ranges[i].lo + 1);
            h = fnv1a64_u64(h, g_ranges[i].lo ^ (g_ranges[i].hi << 1));
        }
        ulong expected_cells = cast(ulong)(rx1[q] - rx0[q] + 1) * cast(ulong)(ry1[q] - ry0[q] + 1);
        if (covered_cells != expected_cells) return 0xDEAD0003UL ^ q;
        h = fnv1a64_u64(h, rc);
    }

    // 3. Exhaustive 3D Skilling Hilbert bijectivity & unit-step adjacency check (bits=4, 16^3=4096)
    enum uint BITS3 = 4;
    enum uint N3 = 1u << (BITS3 * 3); // 4096
    uint px3 = 0, py3 = 0, pz3 = 0;
    for (uint d = 0; d < N3; d++) {
        uint x = 0, y = 0, z = 0;
        hilbert2xyz(d, BITS3, &x, &y, &z);
        ulong d_back = xyz2hilbert(x, y, z, BITS3);
        if (d_back != d) return 0xDEAD0004UL ^ d;
        if (d > 0) {
            uint manh = abs_diff(x, px3) + abs_diff(y, py3) + abs_diff(z, pz3);
            if (manh != 1) return 0xDEAD0005UL ^ d;
        }
        px3 = x;
        py3 = y;
        pz3 = z;
        if ((d & 31u) == 0) {
            h = fnv1a64_u64(h, (cast(ulong)(x) << 32) | (cast(ulong)(y) << 16) | z);
        }
    }

    // 4. High-order (bits=16, 48-bit index) 3D point cloud spatial sorting & roundtrip check
    ulong rng = 0x48494C4245525433UL;
    enum uint CLOUD_N = 1024;
    for (uint i = 0; i < CLOUD_N; i++) {
        uint x = cast(uint)(splitmix64(&rng) & 0xFFFFUL);
        uint y = cast(uint)(splitmix64(&rng) & 0xFFFFUL);
        uint z = cast(uint)(splitmix64(&rng) & 0xFFFFUL);
        ulong hk = xyz2hilbert(x, y, z, 16);
        uint rx = 0, ry = 0, rz = 0;
        hilbert2xyz(hk, 16, &rx, &ry, &rz);
        if (rx != x || ry != y || rz != z) return 0xDEAD0006UL ^ i;
        g_pts3[i] = Point3H(hk, x, y, z);
    }
    sort_points_hilbert(&g_pts3[0], CLOUD_N);

    ulong l1_sum = 0;
    for (uint i = 0; i < CLOUD_N; i++) {
        if (i > 0) {
            l1_sum += abs_diff(g_pts3[i].x, g_pts3[i - 1].x)
                    + abs_diff(g_pts3[i].y, g_pts3[i - 1].y)
                    + abs_diff(g_pts3[i].z, g_pts3[i - 1].z);
        }
        h = fnv1a64_u64(h, g_pts3[i].hkey);
    }
    h = fnv1a64_u64(h, l1_sum);

    return h;
}
