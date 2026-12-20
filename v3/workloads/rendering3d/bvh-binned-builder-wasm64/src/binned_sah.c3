module binned_sah;
import math3d;
import scene;

const int MAX_BVH_NODES = 4096;
const int NUM_BINS = 12;

struct BvhNode
{
    Aabb bounds;
    int left_first; // if tri_count > 0: first primitive index in prim_idx; else: left child index
    int tri_count;  // > 0 means leaf, 0 means internal (right child is left_first + 1 or explicit)
    int right_child;
}

struct BvhTree
{
    BvhNode[MAX_BVH_NODES] nodes;
    int[scene::MAX_TRIS] prim_idx;
    int node_count;
}

struct Bin
{
    Aabb bounds;
    int count;
}

fn void update_node_bounds(BvhTree* bvh, SceneData* sc, int node_idx)
{
    BvhNode* node = &bvh.nodes[node_idx];
    Aabb b = math3d::aabb_empty();
    for (int i = 0; i < node.tri_count; i++)
    {
        int p = bvh.prim_idx[node.left_first + i];
        b = math3d::aabb_union(b, sc.tris[p].bounds);
    }
    node.bounds = b;
}

fn void subdivide_binned_sah(BvhTree* bvh, SceneData* sc, int node_idx)
{
    BvhNode* node = &bvh.nodes[node_idx];
    if (node.tri_count <= 4 || bvh.node_count + 2 >= MAX_BVH_NODES) return;

    int first = node.left_first;
    int count = node.tri_count;

    // Compute centroid bounding box for the node's primitives
    Aabb cb = math3d::aabb_empty();
    for (int i = 0; i < count; i++)
    {
        int p = bvh.prim_idx[first + i];
        math3d::aabb_grow_point(&cb, sc.tris[p].centroid);
    }

    float best_cost = 1e30f;
    int best_axis = -1;
    float best_split = 0.0f;

    Bin[NUM_BINS] bins;
    Aabb[NUM_BINS] right_boxes;
    int[NUM_BINS] right_counts;

    for (int axis = 0; axis < 3; axis++)
    {
        float bmin = cb.min[axis];
        float bmax = cb.max[axis];
        float span = bmax - bmin;
        if (span < 1e-6f) continue;

        for (int b = 0; b < NUM_BINS; b++)
        {
            bins[b].bounds = math3d::aabb_empty();
            bins[b].count = 0;
        }

        float scale = (float)NUM_BINS / span;
        for (int i = 0; i < count; i++)
        {
            int p = bvh.prim_idx[first + i];
            float c = sc.tris[p].centroid[axis];
            int bin_id = (int)((c - bmin) * scale);
            if (bin_id < 0) bin_id = 0;
            if (bin_id >= NUM_BINS) bin_id = NUM_BINS - 1;
            bins[bin_id].count += 1;
            bins[bin_id].bounds = math3d::aabb_union(bins[bin_id].bounds, sc.tris[p].bounds);
        }

        // Right-to-left suffix scan
        Aabb cur_r = math3d::aabb_empty();
        int cur_rc = 0;
        for (int b = NUM_BINS - 1; b >= 1; b--)
        {
            cur_r = math3d::aabb_union(cur_r, bins[b].bounds);
            cur_rc += bins[b].count;
            right_boxes[b - 1] = cur_r;
            right_counts[b - 1] = cur_rc;
        }

        // Left-to-right prefix sweep evaluating 11 split planes
        Aabb cur_l = math3d::aabb_empty();
        int cur_lc = 0;
        float bin_width = span / (float)NUM_BINS;
        for (int s = 0; s < NUM_BINS - 1; s++)
        {
            cur_l = math3d::aabb_union(cur_l, bins[s].bounds);
            cur_lc += bins[s].count;
            int rc = right_counts[s];
            if (cur_lc == 0 || rc == 0) continue;

            float cost = (float)cur_lc * math3d::aabb_half_area(cur_l) +
                         (float)rc * math3d::aabb_half_area(right_boxes[s]);
            if (cost < best_cost)
            {
                best_cost = cost;
                best_axis = axis;
                best_split = bmin + (float)(s + 1) * bin_width;
            }
        }
    }

    float leaf_cost = (float)count * math3d::aabb_half_area(node.bounds);
    if (best_axis == -1 || (best_cost >= leaf_cost && count <= 8)) return;

    int i = first;
    int j = first + count - 1;
    while (i <= j)
    {
        int pi = bvh.prim_idx[i];
        if (sc.tris[pi].centroid[best_axis] < best_split)
        {
            i += 1;
        }
        else
        {
            int pj = bvh.prim_idx[j];
            bvh.prim_idx[i] = pj;
            bvh.prim_idx[j] = pi;
            j -= 1;
        }
    }

    int left_count = i - first;
    if (left_count == 0 || left_count == count)
    {
        left_count = count / 2;
    }

    int left_idx = bvh.node_count;
    int right_idx = bvh.node_count + 1;
    bvh.node_count += 2;

    bvh.nodes[left_idx].left_first = first;
    bvh.nodes[left_idx].tri_count = left_count;
    bvh.nodes[left_idx].right_child = -1;

    bvh.nodes[right_idx].left_first = first + left_count;
    bvh.nodes[right_idx].tri_count = count - left_count;
    bvh.nodes[right_idx].right_child = -1;

    node.left_first = left_idx;
    node.right_child = right_idx;
    node.tri_count = 0;

    update_node_bounds(bvh, sc, left_idx);
    update_node_bounds(bvh, sc, right_idx);

    subdivide_binned_sah(bvh, sc, left_idx);
    subdivide_binned_sah(bvh, sc, right_idx);
}

fn void build_wald_bvh(BvhTree* bvh, SceneData* sc)
{
    for (int i = 0; i < sc.tri_count; i++)
    {
        bvh.prim_idx[i] = i;
    }
    bvh.node_count = 1;
    bvh.nodes[0].left_first = 0;
    bvh.nodes[0].tri_count = sc.tri_count;
    bvh.nodes[0].right_child = -1;
    update_node_bounds(bvh, sc, 0);
    subdivide_binned_sah(bvh, sc, 0);
}

fn float compute_sah_cost(BvhTree* bvh)
{
    float root_area = math3d::aabb_half_area(bvh.nodes[0].bounds);
    if (root_area < 1e-8f) return 0.0f;
    float total = 0.0f;
    for (int i = 0; i < bvh.node_count; i++)
    {
        float a = math3d::aabb_half_area(bvh.nodes[i].bounds) / root_area;
        if (bvh.nodes[i].tri_count > 0)
        {
            total += a * (float)bvh.nodes[i].tri_count;
        }
        else
        {
            total += a;
        }
    }
    return total;
}
