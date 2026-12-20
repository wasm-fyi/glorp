module bvh_refit;
import math3d;
import mesh_deform;

const int MAX_NODES = 4096;
const float AABB_MARGIN = 0.015f;

struct BvhNode
{
    Vec4 aabb_min;
    Vec4 aabb_max;
    int parent;
    int left;
    int right;
    int tri_idx; // >= 0 for leaf, -1 for internal
    uint visit_stamp;
}

struct BvhTree
{
    BvhNode[MAX_NODES] nodes;
    int[mesh_deform::N_TRIS] tri_order;
    uint[mesh_deform::N_TRIS] morton_keys;
    int[mesh_deform::N_TRIS] leaf_of_tri;
    Vec4[mesh_deform::N_TRIS] leaf_min;
    Vec4[mesh_deform::N_TRIS] leaf_max;
    int node_count;
    int root;
    uint refit_epoch;
}

fn uint expand_bits_10(uint v) @inline
{
    v = (v | (v << 16)) & 0x030000FF;
    v = (v | (v <<  8)) & 0x0300F00F;
    v = (v | (v <<  4)) & 0x030C30C3;
    v = (v | (v <<  2)) & 0x09249249;
    return v;
}

fn uint morton3d(Vec4 p, Vec4 world_min, Vec4 inv_extent) @inline
{
    Vec4 norm = (p - world_min) * inv_extent;
    // Clamp and cast to integer (exercises saturating-float-to-int in wasm2)
    float fx = norm[0] * 1023.0f;
    float fy = norm[1] * 1023.0f;
    float fz = norm[2] * 1023.0f;
    if (fx < 0.0f) { fx = 0.0f; } else if (fx > 1023.0f) { fx = 1023.0f; }
    if (fy < 0.0f) { fy = 0.0f; } else if (fy > 1023.0f) { fy = 1023.0f; }
    if (fz < 0.0f) { fz = 0.0f; } else if (fz > 1023.0f) { fz = 1023.0f; }

    uint ix = (uint)(int)fx;
    uint iy = (uint)(int)fy;
    uint iz = (uint)(int)fz;
    return (expand_bits_10(ix) << 2) | (expand_bits_10(iy) << 1) | expand_bits_10(iz);
}

fn void compute_tri_bounds(ClothMesh* m, int t, Vec4* out_min, Vec4* out_max) @inline
{
    Vec4 p0 = m.pos[m.tri_v0[t]];
    Vec4 p1 = m.pos[m.tri_v1[t]];
    Vec4 p2 = m.pos[m.tri_v2[t]];
    Vec4 pad = math3d::vec4_splat(AABB_MARGIN);
    *out_min = math3d::vec4_min(p0, math3d::vec4_min(p1, p2)) - pad;
    *out_max = math3d::vec4_max(p0, math3d::vec4_max(p1, p2)) + pad;
}

fn void sort_morton_range(BvhTree* tree, int lo, int hi)
{
    // In-place quicksort over Morton codes (2048 elements -> shallow depth)
    if (hi - lo <= 16)
    {
        for (int i = lo + 1; i <= hi; i++)
        {
            uint k = tree.morton_keys[i];
            int idx = tree.tri_order[i];
            int j = i - 1;
            while (j >= lo && tree.morton_keys[j] > k)
            {
                tree.morton_keys[j + 1] = tree.morton_keys[j];
                tree.tri_order[j + 1] = tree.tri_order[j];
                j--;
            }
            tree.morton_keys[j + 1] = k;
            tree.tri_order[j + 1] = idx;
        }
        return;
    }

    uint pivot = tree.morton_keys[(lo + hi) >> 1];
    int i = lo;
    int j = hi;
    while (i <= j)
    {
        while (tree.morton_keys[i] < pivot) i++;
        while (tree.morton_keys[j] > pivot) j--;
        if (i <= j)
        {
            uint tk = tree.morton_keys[i];
            tree.morton_keys[i] = tree.morton_keys[j];
            tree.morton_keys[j] = tk;
            int to = tree.tri_order[i];
            tree.tri_order[i] = tree.tri_order[j];
            tree.tri_order[j] = to;
            i++;
            j--;
        }
    }
    if (lo < j) sort_morton_range(tree, lo, j);
    if (i < hi) sort_morton_range(tree, i, hi);
}

fn int build_recursive(BvhTree* tree, int start, int end, int parent)
{
    int nid = tree.node_count++;
    tree.nodes[nid].parent = parent;
    tree.nodes[nid].visit_stamp = 0;

    if (end - start == 1)
    {
        int t = tree.tri_order[start];
        tree.nodes[nid].left = -1;
        tree.nodes[nid].right = -1;
        tree.nodes[nid].tri_idx = t;
        tree.nodes[nid].aabb_min = tree.leaf_min[t];
        tree.nodes[nid].aabb_max = tree.leaf_max[t];
        tree.leaf_of_tri[t] = nid;
        return nid;
    }

    int mid = (start + end) >> 1;
    int lch = build_recursive(tree, start, mid, nid);
    int rch = build_recursive(tree, mid, end, nid);

    tree.nodes[nid].left = lch;
    tree.nodes[nid].right = rch;
    tree.nodes[nid].tri_idx = -1;
    tree.nodes[nid].aabb_min = math3d::vec4_min(tree.nodes[lch].aabb_min, tree.nodes[rch].aabb_min);
    tree.nodes[nid].aabb_max = math3d::vec4_max(tree.nodes[lch].aabb_max, tree.nodes[rch].aabb_max);
    return nid;
}

fn void bvh_build_initial(BvhTree* tree, ClothMesh* m)
{
    tree.node_count = 0;
    tree.refit_epoch = 1;

    Vec4 wmin = math3d::vec4_splat(1e30f);
    Vec4 wmax = math3d::vec4_splat(-1e30f);

    for (int t = 0; t < mesh_deform::N_TRIS; t++)
    {
        Vec4 bmin, bmax;
        compute_tri_bounds(m, t, &bmin, &bmax);
        tree.leaf_min[t] = bmin;
        tree.leaf_max[t] = bmax;
        wmin = math3d::vec4_min(wmin, bmin);
        wmax = math3d::vec4_max(wmax, bmax);
        tree.tri_order[t] = t;
    }

    Vec4 ext = wmax - wmin;
    Vec4 inv_ext = {
        ext[0] > 1e-6f ? 1.0f / ext[0] : 0.0f,
        ext[1] > 1e-6f ? 1.0f / ext[1] : 0.0f,
        ext[2] > 1e-6f ? 1.0f / ext[2] : 0.0f,
        0.0f
    };

    Vec4 half = math3d::vec4_splat(0.5f);
    for (int t = 0; t < mesh_deform::N_TRIS; t++)
    {
        Vec4 c = (tree.leaf_min[t] + tree.leaf_max[t]) * half;
        tree.morton_keys[t] = morton3d(c, wmin, inv_ext);
    }

    sort_morton_range(tree, 0, mesh_deform::N_TRIS - 1);
    tree.root = build_recursive(tree, 0, mesh_deform::N_TRIS, -1);
}

// Incremental O(N) bottom-up refit:
// Updates leaf AABBs, marks dirty ancestors via refit_epoch, and merges children bottom-up
// without any top-down rebuild.
fn uint bvh_refit_incremental(BvhTree* tree, ClothMesh* m)
{
    tree.refit_epoch++;
    uint epoch = tree.refit_epoch;
    uint refitted_nodes = 0;

    // Step 1: update leaves and propagate bottom-up along parent links.
    // Note: in a binary tree built in pre-order, every internal node has two children.
    // We use a frontier queue of dirty parent nodes or bottom-up topological index walk:
    // Since build_recursive assigns parent nid < child nid, reverse node order (node_count-1 down to 0)
    // is an exact bottom-up topological order!
    for (int t = 0; t < mesh_deform::N_TRIS; t++)
    {
        Vec4 tight_min, tight_max;
        compute_tri_bounds(m, t, &tight_min, &tight_max);

        int nid = tree.leaf_of_tri[t];
        // Update leaf if tight bounds escaped fat box or shrunk significantly
        if (!math3d::aabb_contains(tree.nodes[nid].aabb_min, tree.nodes[nid].aabb_max, tight_min, tight_max))
        {
            Vec4 fat = math3d::vec4_splat(AABB_MARGIN * 0.75f);
            tree.nodes[nid].aabb_min = tight_min - fat;
            tree.nodes[nid].aabb_max = tight_max + fat;
            int p = tree.nodes[nid].parent;
            if (p >= 0) tree.nodes[p].visit_stamp = epoch;
            refitted_nodes++;
        }
        else
        {
            // Periodically tighten shrunk leaves (every 4 frames)
            if ((epoch & 3) == 0)
            {
                tree.nodes[nid].aabb_min = tight_min;
                tree.nodes[nid].aabb_max = tight_max;
                int p = tree.nodes[nid].parent;
                if (p >= 0) tree.nodes[p].visit_stamp = epoch;
                refitted_nodes++;
            }
        }
    }

    // Step 2: reverse-index bottom-up pass (all children have larger indices than their parent)
    for (int nid = tree.node_count - 1; nid >= 0; nid--)
    {
        if (tree.nodes[nid].tri_idx >= 0) continue; // leaf
        if (tree.nodes[nid].visit_stamp != epoch) continue;

        int lch = tree.nodes[nid].left;
        int rch = tree.nodes[nid].right;
        Vec4 new_min = math3d::vec4_min(tree.nodes[lch].aabb_min, tree.nodes[rch].aabb_min);
        Vec4 new_max = math3d::vec4_max(tree.nodes[lch].aabb_max, tree.nodes[rch].aabb_max);

        tree.nodes[nid].aabb_min = new_min;
        tree.nodes[nid].aabb_max = new_max;
        refitted_nodes++;

        int p = tree.nodes[nid].parent;
        if (p >= 0) tree.nodes[p].visit_stamp = epoch;
    }

    return refitted_nodes;
}

fn bool tris_share_vertex(ClothMesh* m, int ta, int tb) @inline
{
    int a0 = m.tri_v0[ta]; int a1 = m.tri_v1[ta]; int a2 = m.tri_v2[ta];
    int b0 = m.tri_v0[tb]; int b1 = m.tri_v1[tb]; int b2 = m.tri_v2[tb];
    if (a0 == b0 || a0 == b1 || a0 == b2) return true;
    if (a1 == b0 || a1 == b1 || a1 == b2) return true;
    if (a2 == b0 || a2 == b1 || a2 == b2) return true;
    return false;
}

fn uint bvh_count_self_overlaps(BvhTree* tree, ClothMesh* m)
{
    int[128] stack;
    uint overlaps = 0;

    // Query every 4th triangle against the refitted BVH
    for (int t = 0; t < mesh_deform::N_TRIS; t += 4)
    {
        Vec4 qmin = tree.nodes[tree.leaf_of_tri[t]].aabb_min;
        Vec4 qmax = tree.nodes[tree.leaf_of_tri[t]].aabb_max;

        int sp = 0;
        stack[sp++] = tree.root;
        while (sp > 0)
        {
            int nid = stack[--sp];
            if (!math3d::aabb_overlaps(qmin, qmax, tree.nodes[nid].aabb_min, tree.nodes[nid].aabb_max))
            {
                continue;
            }
            int leaf_t = tree.nodes[nid].tri_idx;
            if (leaf_t >= 0)
            {
                if (leaf_t > t && !tris_share_vertex(m, t, leaf_t))
                {
                    overlaps++;
                }
            }
            else
            {
                if (sp < 126)
                {
                    stack[sp++] = tree.nodes[nid].left;
                    stack[sp++] = tree.nodes[nid].right;
                }
            }
        }
    }
    return overlaps;
}
