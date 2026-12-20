#include "sim.h"
#include <string.h>

typedef struct {
    int32_t node_idx;
    int32_t depth;
} BuildTask;

static inline int32_t alloc_node(Octree *tree, float cx, float cy, float cz, float size,
                                 int32_t start, int32_t count) {
    if (tree->node_count >= MAX_NODES) return -1;
    int32_t idx = tree->node_count++;
    OctreeNode *nd = &tree->nodes[idx];
    nd->cx = cx;
    nd->cy = cy;
    nd->cz = cz;
    nd->size = size;
    for (int k = 0; k < 8; k++) nd->child[k] = -1;
    nd->start = start;
    nd->count = count;
    nd->is_leaf = 1;
    nd->mass = 0.0f;
    nd->com_x = 0.0f;
    nd->com_y = 0.0f;
    nd->com_z = 0.0f;
    nd->qxx = 0.0f; nd->qyy = 0.0f; nd->qzz = 0.0f;
    nd->qxy = 0.0f; nd->qxz = 0.0f; nd->qyz = 0.0f;
    return idx;
}

static void permute_slice(float *arr, float *scratch, const uint32_t *perm,
                          int32_t start, int32_t count) {
    for (int32_t i = 0; i < count; i++) {
        scratch[i] = arr[perm[i]];
    }
    memcpy(arr + start, scratch, (size_t)count * sizeof(float));
}

void sim_build_octree(ParticleSystem *ps, Octree *tree) {
    sim_compute_bounds_simd(ps, tree->root_min, tree->root_max);
    sim_morton_sort_particles(ps, tree->root_min, tree->root_max);

    float dx = tree->root_max[0] - tree->root_min[0];
    float dy = tree->root_max[1] - tree->root_min[1];
    float dz = tree->root_max[2] - tree->root_min[2];
    float root_size = dx;
    if (dy > root_size) root_size = dy;
    if (dz > root_size) root_size = dz;
    root_size = root_size * 1.002f + 1e-3f;

    float rcx = 0.5f * (tree->root_min[0] + tree->root_max[0]);
    float rcy = 0.5f * (tree->root_min[1] + tree->root_max[1]);
    float rcz = 0.5f * (tree->root_min[2] + tree->root_max[2]);

    tree->node_count = 0;
    tree->max_depth = 0;
    int32_t root = alloc_node(tree, rcx, rcy, rcz, root_size, 0, ps->n);

    BuildTask stack[256];
    int32_t sp = 0;
    stack[sp++] = (BuildTask){ root, 0 };

    while (sp > 0) {
        BuildTask task = stack[--sp];
        OctreeNode *nd = &tree->nodes[task.node_idx];
        if (task.depth > tree->max_depth) tree->max_depth = task.depth;

        if (nd->count <= LEAF_CAP || task.depth >= MAX_DEPTH || tree->node_count + 8 >= MAX_NODES) {
            nd->is_leaf = 1;
            continue;
        }

        int32_t start = nd->start;
        int32_t count = nd->count;
        float cx = nd->cx;
        float cy = nd->cy;
        float cz = nd->cz;
        float child_size = nd->size * 0.5f;
        float qtr = nd->size * 0.25f;

        /* 8-way octant counting sort on [start, start + count) */
        int32_t oct_counts[8] = {0, 0, 0, 0, 0, 0, 0, 0};
        for (int32_t i = 0; i < count; i++) {
            int32_t pid = start + i;
            int32_t oct = (ps->px[pid] >= cx ? 1 : 0)
                        | (ps->py[pid] >= cy ? 2 : 0)
                        | (ps->pz[pid] >= cz ? 4 : 0);
            oct_counts[oct]++;
        }

        int32_t oct_offsets[8];
        int32_t oct_cursor[8];
        int32_t acc = 0;
        for (int o = 0; o < 8; o++) {
            oct_offsets[o] = acc;
            oct_cursor[o] = acc;
            acc += oct_counts[o];
        }

        for (int32_t i = 0; i < count; i++) {
            int32_t pid = start + i;
            int32_t oct = (ps->px[pid] >= cx ? 1 : 0)
                        | (ps->py[pid] >= cy ? 2 : 0)
                        | (ps->pz[pid] >= cz ? 4 : 0);
            ps->order[oct_cursor[oct]++] = (uint32_t)pid;
        }

        permute_slice(ps->px,   ps->scratch, ps->order, start, count);
        permute_slice(ps->py,   ps->scratch, ps->order, start, count);
        permute_slice(ps->pz,   ps->scratch, ps->order, start, count);
        permute_slice(ps->vx,   ps->scratch, ps->order, start, count);
        permute_slice(ps->vy,   ps->scratch, ps->order, start, count);
        permute_slice(ps->vz,   ps->scratch, ps->order, start, count);
        permute_slice(ps->mass, ps->scratch, ps->order, start, count);

        nd->is_leaf = 0;
        for (int o = 0; o < 8; o++) {
            if (oct_counts[o] == 0) continue;
            float ncx = cx + ((o & 1) ? qtr : -qtr);
            float ncy = cy + ((o & 2) ? qtr : -qtr);
            float ncz = cz + ((o & 4) ? qtr : -qtr);
            int32_t cidx = alloc_node(tree, ncx, ncy, ncz, child_size,
                                      start + oct_offsets[o], oct_counts[o]);
            /* Refresh pointer in case tree->nodes were ever reallocated (fixed pool here) */
            tree->nodes[task.node_idx].child[o] = cidx;
            if (cidx >= 0 && oct_counts[o] > LEAF_CAP && sp < 256) {
                stack[sp++] = (BuildTask){ cidx, task.depth + 1 };
            }
        }
    }

    /* Bottom-up multipole aggregation: monopole COM + exact symmetric quadrupole tensor Q_ab.
       Reverse node index order is guaranteed post-order since children always have index > parent. */
    for (int32_t idx = tree->node_count - 1; idx >= 0; idx--) {
        OctreeNode *nd = &tree->nodes[idx];
        if (nd->is_leaf) {
            float msum = 0.0f;
            float mx = 0.0f, my = 0.0f, mz = 0.0f;
            int32_t end = nd->start + nd->count;
            for (int32_t i = nd->start; i < end; i++) {
                float m = ps->mass[i];
                msum += m;
                mx += m * ps->px[i];
                my += m * ps->py[i];
                mz += m * ps->pz[i];
            }
            nd->mass = msum;
            if (msum > 0.0f) {
                float inv_m = 1.0f / msum;
                float cx = mx * inv_m;
                float cy = my * inv_m;
                float cz = mz * inv_m;
                nd->com_x = cx;
                nd->com_y = cy;
                nd->com_z = cz;

                float qxx = 0.0f, qyy = 0.0f, qzz = 0.0f;
                float qxy = 0.0f, qxz = 0.0f, qyz = 0.0f;
                for (int32_t i = nd->start; i < end; i++) {
                    float m = ps->mass[i];
                    float rx = ps->px[i] - cx;
                    float ry = ps->py[i] - cy;
                    float rz = ps->pz[i] - cz;
                    float r2 = rx * rx + ry * ry + rz * rz;
                    qxx += m * (3.0f * rx * rx - r2);
                    qyy += m * (3.0f * ry * ry - r2);
                    qzz += m * (3.0f * rz * rz - r2);
                    qxy += m * (3.0f * rx * ry);
                    qxz += m * (3.0f * rx * rz);
                    qyz += m * (3.0f * ry * rz);
                }
                nd->qxx = qxx; nd->qyy = qyy; nd->qzz = qzz;
                nd->qxy = qxy; nd->qxz = qxz; nd->qyz = qyz;
            }
        } else {
            float msum = 0.0f;
            float mx = 0.0f, my = 0.0f, mz = 0.0f;
            for (int o = 0; o < 8; o++) {
                int32_t cidx = nd->child[o];
                if (cidx < 0) continue;
                const OctreeNode *ch = &tree->nodes[cidx];
                msum += ch->mass;
                mx += ch->mass * ch->com_x;
                my += ch->mass * ch->com_y;
                mz += ch->mass * ch->com_z;
            }
            nd->mass = msum;
            if (msum > 0.0f) {
                float inv_m = 1.0f / msum;
                float cx = mx * inv_m;
                float cy = my * inv_m;
                float cz = mz * inv_m;
                nd->com_x = cx;
                nd->com_y = cy;
                nd->com_z = cz;

                /* Parallel-axis theorem for symmetric traceless quadrupole tensor */
                float qxx = 0.0f, qyy = 0.0f, qzz = 0.0f;
                float qxy = 0.0f, qxz = 0.0f, qyz = 0.0f;
                for (int o = 0; o < 8; o++) {
                    int32_t cidx = nd->child[o];
                    if (cidx < 0) continue;
                    const OctreeNode *ch = &tree->nodes[cidx];
                    float cm = ch->mass;
                    float rx = ch->com_x - cx;
                    float ry = ch->com_y - cy;
                    float rz = ch->com_z - cz;
                    float r2 = rx * rx + ry * ry + rz * rz;
                    qxx += ch->qxx + cm * (3.0f * rx * rx - r2);
                    qyy += ch->qyy + cm * (3.0f * ry * ry - r2);
                    qzz += ch->qzz + cm * (3.0f * rz * rz - r2);
                    qxy += ch->qxy + cm * (3.0f * rx * ry);
                    qxz += ch->qxz + cm * (3.0f * rx * rz);
                    qyz += ch->qyz + cm * (3.0f * ry * rz);
                }
                nd->qxx = qxx; nd->qyy = qyy; nd->qzz = qzz;
                nd->qxy = qxy; nd->qxz = qxz; nd->qyz = qyz;
            }
        }
    }
}
