module morton_hlbvh;
import math3d;
import scene;
import binned_sah;

fn uint expand_bits_10(uint v) @inline
{
    v = (v * 0x00010001u) & 0xFF0000FFu;
    v = (v * 0x00000101u) & 0x0F00F00Fu;
    v = (v * 0x00000011u) & 0xC30C30C3u;
    v = (v * 0x00000005u) & 0x49249249u;
    return v;
}

fn uint morton3d_30bit(float x, float y, float z) @inline
{
    float cx = math3d::f32_clamp(x * 1024.0f, 0.0f, 1023.0f);
    float cy = math3d::f32_clamp(y * 1024.0f, 0.0f, 1023.0f);
    float cz = math3d::f32_clamp(z * 1024.0f, 0.0f, 1023.0f);
    uint xx = expand_bits_10((uint)cx);
    uint yy = expand_bits_10((uint)cy);
    uint zz = expand_bits_10((uint)cz);
    return (xx << 2) | (yy << 1) | zz;
}

struct MortonWork
{
    uint[scene::MAX_TRIS] codes;
    uint[scene::MAX_TRIS] tmp_codes;
    int[scene::MAX_TRIS] tmp_idx;
    int[binned_sah::MAX_BVH_NODES] parent;
    int[binned_sah::MAX_BVH_NODES] visited;
}

fn void radix_sort_morton(MortonWork* wk, int* idx_arr, int n)
{
    int[256] counts;
    for (int shift = 0; shift < 32; shift += 8)
    {
        for (int b = 0; b < 256; b++) counts[b] = 0;
        for (int i = 0; i < n; i++)
        {
            uint bucket = (wk.codes[i] >> shift) & 0xFFu;
            counts[bucket] += 1;
        }
        int sum = 0;
        for (int b = 0; b < 256; b++)
        {
            int c = counts[b];
            counts[b] = sum;
            sum += c;
        }
        for (int i = 0; i < n; i++)
        {
            uint c = wk.codes[i];
            uint bucket = (c >> shift) & 0xFFu;
            int dst = counts[bucket];
            counts[bucket] = dst + 1;
            wk.tmp_codes[dst] = c;
            wk.tmp_idx[dst] = idx_arr[i];
        }
        for (int i = 0; i < n; i++)
        {
            wk.codes[i] = wk.tmp_codes[i];
            idx_arr[i] = wk.tmp_idx[i];
        }
    }
}

// Longest common prefix of 30-bit Morton codes (tie-breaking on index i vs j)
fn int delta_lcp(uint* codes, int n, int i, int j) @inline
{
    if (j < 0 || j >= n) return -1;
    uint ci = codes[i];
    uint cj = codes[j];
    if (ci == cj)
    {
        return 32 + (int)math3d::clz32((uint)(i ^ j));
    }
    return (int)math3d::clz32(ci ^ cj);
}

// Bottom-up treelet SAH rotation optimizer on internal nodes
fn void optimize_treelet_sah(BvhTree* bvh, int node_idx)
{
    BvhNode* n = &bvh.nodes[node_idx];
    if (n.tri_count > 0) return;

    int l = n.left_first;
    int r = n.right_child;
    optimize_treelet_sah(bvh, l);
    optimize_treelet_sah(bvh, r);

    // Evaluate treelet rotations if left or right child is also internal
    // Case 1: ((A, B), C) -> rotate A up: (A, (B, C)) or rotate B up: (B, (A, C))
    if (bvh.nodes[l].tri_count == 0)
    {
        int a = bvh.nodes[l].left_first;
        int b = bvh.nodes[l].right_child;
        int c = r;
        float cur_cost = math3d::aabb_half_area(bvh.nodes[l].bounds) + math3d::aabb_half_area(bvh.nodes[c].bounds);

        Aabb bc = math3d::aabb_union(bvh.nodes[b].bounds, bvh.nodes[c].bounds);
        float cost_rot1 = math3d::aabb_half_area(bvh.nodes[a].bounds) + math3d::aabb_half_area(bc);

        Aabb ac = math3d::aabb_union(bvh.nodes[a].bounds, bvh.nodes[c].bounds);
        float cost_rot2 = math3d::aabb_half_area(bvh.nodes[b].bounds) + math3d::aabb_half_area(ac);

        if (cost_rot1 < cur_cost && cost_rot1 <= cost_rot2)
        {
            // (a, (b, c)) reusing l for (b, c)
            bvh.nodes[l].left_first = b;
            bvh.nodes[l].right_child = c;
            bvh.nodes[l].bounds = bc;
            n.left_first = a;
            n.right_child = l;
            return;
        }
        else if (cost_rot2 < cur_cost)
        {
            // (b, (a, c)) reusing l for (a, c)
            bvh.nodes[l].left_first = a;
            bvh.nodes[l].right_child = c;
            bvh.nodes[l].bounds = ac;
            n.left_first = b;
            n.right_child = l;
            return;
        }
    }

    // Case 2: (A, (B, C)) -> rotate C up: ((A, B), C) or rotate B up: ((A, C), B)
    if (bvh.nodes[r].tri_count == 0)
    {
        int a = l;
        int b = bvh.nodes[r].left_first;
        int c = bvh.nodes[r].right_child;
        float cur_cost = math3d::aabb_half_area(bvh.nodes[a].bounds) + math3d::aabb_half_area(bvh.nodes[r].bounds);

        Aabb ab = math3d::aabb_union(bvh.nodes[a].bounds, bvh.nodes[b].bounds);
        float cost_rot1 = math3d::aabb_half_area(ab) + math3d::aabb_half_area(bvh.nodes[c].bounds);

        Aabb ac = math3d::aabb_union(bvh.nodes[a].bounds, bvh.nodes[c].bounds);
        float cost_rot2 = math3d::aabb_half_area(ac) + math3d::aabb_half_area(bvh.nodes[b].bounds);

        if (cost_rot1 < cur_cost && cost_rot1 <= cost_rot2)
        {
            bvh.nodes[r].left_first = a;
            bvh.nodes[r].right_child = b;
            bvh.nodes[r].bounds = ab;
            n.left_first = r;
            n.right_child = c;
        }
        else if (cost_rot2 < cur_cost)
        {
            bvh.nodes[r].left_first = a;
            bvh.nodes[r].right_child = c;
            bvh.nodes[r].bounds = ac;
            n.left_first = r;
            n.right_child = b;
        }
    }
}

fn void build_hlbvh_morton(BvhTree* bvh, SceneData* sc, MortonWork* wk)
{
    int n = sc.tri_count;
    if (n <= 1) return;

    Vec4 cmin = sc.centroid_bounds.min;
    Vec4 cext = sc.centroid_bounds.max - cmin;
    float inv_x = cext[0] > 1e-6f ? (1.0f / cext[0]) : 0.0f;
    float inv_y = cext[1] > 1e-6f ? (1.0f / cext[1]) : 0.0f;
    float inv_z = cext[2] > 1e-6f ? (1.0f / cext[2]) : 0.0f;

    for (int i = 0; i < n; i++)
    {
        bvh.prim_idx[i] = i;
        Vec4 c = sc.tris[i].centroid - cmin;
        wk.codes[i] = morton3d_30bit(c[0] * inv_x, c[1] * inv_y, c[2] * inv_z);
    }

    radix_sort_morton(wk, &bvh.prim_idx[0], n);

    // Karras (2012) binary radix tree: internal nodes [0 .. n-2], leaf nodes [n-1 .. 2n-2]
    bvh.node_count = 2 * n - 1;
    for (int i = 0; i < bvh.node_count; i++)
    {
        wk.parent[i] = -1;
        wk.visited[i] = 0;
    }

    for (int i = 0; i < n; i++)
    {
        int leaf_idx = (n - 1) + i;
        int p = bvh.prim_idx[i];
        bvh.nodes[leaf_idx].bounds = sc.tris[p].bounds;
        bvh.nodes[leaf_idx].left_first = i;
        bvh.nodes[leaf_idx].tri_count = 1;
        bvh.nodes[leaf_idx].right_child = -1;
    }

    for (int i = 0; i < n - 1; i++)
    {
        int d_r = delta_lcp(&wk.codes[0], n, i, i + 1);
        int d_l = delta_lcp(&wk.codes[0], n, i, i - 1);
        int d = (d_r > d_l) ? 1 : -1;

        int delta_min = delta_lcp(&wk.codes[0], n, i, i - d);
        int l_max = 2;
        while (delta_lcp(&wk.codes[0], n, i, i + l_max * d) > delta_min)
        {
            l_max <<= 1;
        }
        int l = 0;
        for (int t = l_max >> 1; t >= 1; t >>= 1)
        {
            if (delta_lcp(&wk.codes[0], n, i, i + (l + t) * d) > delta_min)
            {
                l += t;
            }
        }
        int j = i + l * d;

        int delta_node = delta_lcp(&wk.codes[0], n, i, j);
        int s = 0;
        int div = 2;
        while (true)
        {
            int t = (l + div - 1) / div;
            if (t < 1) break;
            if (delta_lcp(&wk.codes[0], n, i, i + (s + t) * d) > delta_node)
            {
                s += t;
            }
            if (div > l) break;
            div <<= 1;
        }
        int split = i + s * d + (d < 0 ? d : 0);

        int lo = i < j ? i : j;
        int hi = i > j ? i : j;
        int left_child = (lo == split) ? ((n - 1) + split) : split;
        int right_child = (hi == split + 1) ? ((n - 1) + split + 1) : (split + 1);

        bvh.nodes[i].left_first = left_child;
        bvh.nodes[i].right_child = right_child;
        bvh.nodes[i].tri_count = 0;
        wk.parent[left_child] = i;
        wk.parent[right_child] = i;
    }

    // Bottom-up AABB refit from leaves to root
    for (int i = 0; i < n; i++)
    {
        int cur = wk.parent[(n - 1) + i];
        while (cur >= 0)
        {
            wk.visited[cur] += 1;
            if (wk.visited[cur] < 2) break;
            int lc = bvh.nodes[cur].left_first;
            int rc = bvh.nodes[cur].right_child;
            bvh.nodes[cur].bounds = math3d::aabb_union(bvh.nodes[lc].bounds, bvh.nodes[rc].bounds);
            cur = wk.parent[cur];
        }
    }

    // Treelet SAH restructuring pass (2 sweeps)
    optimize_treelet_sah(bvh, 0);
    optimize_treelet_sah(bvh, 0);
}
