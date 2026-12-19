#include "potree.h"
#include "glorp_shim.h"
#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"
#include <string.h>

static inline uint32_t xorshift32(uint32_t* s) {
    uint32_t x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

static inline float rand_f32(uint32_t* s) {
    return (float)(xorshift32(s) >> 8) * (1.0f / 16777216.0f);
}

static void generate_lidar_scene(PotreeCloud* cloud) {
    const uint32_t N_TERRAIN = 42000;
    const uint32_t N_ARCH = 30000;
    const uint32_t N_TREES = 18000;
    const uint32_t TOTAL = N_TERRAIN + N_ARCH + N_TREES;

    cloud->raw_points = (LidarPoint*)glorp_malloc(TOTAL * sizeof(LidarPoint));
    cloud->raw_count = TOTAL;

    uint32_t rng = 0x504F5452u;
    uint32_t idx = 0;

    // 1. LiDAR Terrain scan [-24, 24]^2 with rocky hills & terrace contours
    for (uint32_t i = 0; i < N_TERRAIN; ++i) {
        float x = (rand_f32(&rng) * 2.0f - 1.0f) * 24.0f;
        float z = (rand_f32(&rng) * 2.0f - 1.0f) * 24.0f;
        float n = stb_perlin_fbm_noise3(x * 0.08f, 0.25f, z * 0.08f, 2.0f, 0.5f, 3);
        float y = 2.6f * n + 0.6f * sinf(x * 0.22f) * cosf(z * 0.22f);
        // Subtle terrace stepping
        float y_terr = floorf(y * 3.0f) / 3.0f * 0.35f + y * 0.65f;

        float elev = clampf((y_terr + 2.5f) / 6.0f, 0.0f, 1.0f);
        uint8_t r = (uint8_t)clampf((0.32f + 0.42f * elev) * 255.0f, 0.0f, 255.0f);
        uint8_t g = (uint8_t)clampf((0.40f + 0.32f * (1.0f - elev)) * 255.0f, 0.0f, 255.0f);
        uint8_t b = (uint8_t)clampf((0.26f + 0.22f * elev) * 255.0f, 0.0f, 255.0f);

        cloud->raw_points[idx++] = (LidarPoint){x, y_terr, z, r, g, b, (uint8_t)(160 + (i & 63))};
    }

    // 2. Architectural colonnade + temple plinth + steps
    for (uint32_t i = 0; i < N_ARCH; ++i) {
        float x = 0, y = 0, z = 0;
        uint8_t r = 215, g = 205, b = 190;
        uint32_t part = i % 10;
        if (part < 6) {
            // 12 fluted columns around courtyard
            int col_id = (int)(i % 12);
            float cx = (col_id < 6) ? -7.5f : 7.5f;
            float cz = -10.0f + (float)(col_id % 6) * 4.0f;
            float ang = rand_f32(&rng) * 6.2831853f;
            float rad = 0.68f + 0.04f * cosf(ang * 12.0f);
            x = cx + rad * cosf(ang);
            z = cz + rad * sinf(ang);
            y = 0.4f + rand_f32(&rng) * 7.8f;
            r = 225; g = 214; b = 196;
        } else if (part < 8) {
            // Entablature roof beams
            int side = (i & 1) ? 1 : -1;
            x = (float)side * (6.7f + rand_f32(&rng) * 1.6f);
            y = 8.2f + rand_f32(&rng) * 1.4f;
            z = -11.0f + rand_f32(&rng) * 22.0f;
            r = 205; g = 195; b = 178;
        } else {
            // Stepped central altar & arch
            int step = (int)(i % 4);
            float hw = 5.2f - (float)step * 0.85f;
            if (rand_f32(&rng) < 0.5f) {
                x = (rand_f32(&rng) * 2.0f - 1.0f) * hw;
                z = ((i & 2) ? 1.0f : -1.0f) * hw;
            } else {
                z = (rand_f32(&rng) * 2.0f - 1.0f) * hw;
                x = ((i & 2) ? 1.0f : -1.0f) * hw;
            }
            y = 0.2f + (float)step * 0.55f + rand_f32(&rng) * 0.55f;
            r = 185; g = 178; b = 168;
        }
        cloud->raw_points[idx++] = (LidarPoint){x, y, z, r, g, b, 220};
    }

    // 3. LiDAR Tree canopy clusters surrounding the courtyard
    const float tree_pos[8][2] = {
        {-15.0f, -12.0f}, {15.0f, -12.0f}, {-16.5f, 4.0f}, {16.5f, 4.0f},
        {-13.5f, 14.0f},  {13.5f, 14.0f},  {-18.0f, -3.0f}, {18.0f, -3.0f}
    };
    for (uint32_t i = 0; i < N_TREES; ++i) {
        int tid = (int)(i % 8);
        float tx = tree_pos[tid][0];
        float tz = tree_pos[tid][1];
        if ((i % 7) == 0) {
            // Trunk
            float ang = rand_f32(&rng) * 6.2831853f;
            float x = tx + 0.45f * cosf(ang);
            float z = tz + 0.45f * sinf(ang);
            float y = rand_f32(&rng) * 5.2f;
            cloud->raw_points[idx++] = (LidarPoint){x, y, z, 118, 86, 62, 140};
        } else {
            // Spherical canopy with turbulent foliage density
            float u = rand_f32(&rng) * 2.0f - 1.0f;
            float phi = rand_f32(&rng) * 6.2831853f;
            float rad = 2.6f * powf(rand_f32(&rng) + 1e-6f, 0.3333333f);
            float uu = 1.0f - u * u;
            float rxy = sqrtf(uu > 0.0f ? uu : 0.0f);
            float x = tx + rad * rxy * cosf(phi);
            float y = 6.5f + rad * u * 0.85f;
            float z = tz + rad * rxy * sinf(phi);
            uint8_t g = (uint8_t)(115 + (i % 85));
            cloud->raw_points[idx++] = (LidarPoint){x, y, z, 65, g, 58, 180};
        }
    }
}

typedef struct {
    uint32_t* indices;
    uint32_t count;
    Vec3 bmin;
    Vec3 bmax;
    uint8_t level;
} BuildJob;

static int32_t build_octree_recursive(
    PotreeCloud* cloud,
    uint32_t* pt_indices,
    uint32_t count,
    Vec3 bmin,
    Vec3 bmax,
    uint8_t level,
    float spacing
) {
    if (UNLIKELY(count == 0 || cloud->node_count >= cloud->node_cap)) {
        return -1;
    }

    int32_t nid = (int32_t)cloud->node_count++;
    OctreeNode* node = &cloud->nodes[nid];
    node->bmin = bmin;
    node->bmax = bmax;
    node->spacing = spacing;
    node->level = level;
    for (int c = 0; c < 8; ++c) node->children[c] = -1;

    const uint32_t MAX_LEAF_PTS = 96;
    const uint8_t MAX_LEVEL = 5;

    if (level >= MAX_LEVEL || count <= MAX_LEAF_PTS) {
        node->is_leaf = 1;
        node->point_start = cloud->lod_point_count;
        node->point_count = count;
        for (uint32_t i = 0; i < count; ++i) {
            cloud->lod_points[cloud->lod_point_count++] = cloud->raw_points[pt_indices[i]];
        }
        return nid;
    }

    node->is_leaf = 0;
    // Potree hierarchical grid subsampling: pick evenly strided representative LOD sample for this node
    uint32_t take = count > 180 ? 180 : count / 2;
    if (take < 16 && count >= 16) take = 16;
    uint32_t stride = count / (take > 0 ? take : 1);
    if (stride < 2) stride = 2;

    node->point_start = cloud->lod_point_count;
    uint32_t kept = 0;
    uint32_t rem_count = 0;

    // Partition indices in-place: every `stride`-th stays at this LOD node, rest go to children
    uint32_t* rem = (uint32_t*)glorp_malloc(count * sizeof(uint32_t));
    for (uint32_t i = 0; i < count; ++i) {
        if ((i % stride) == 0 && kept < 220) {
            cloud->lod_points[cloud->lod_point_count++] = cloud->raw_points[pt_indices[i]];
            kept++;
        } else {
            rem[rem_count++] = pt_indices[i];
        }
    }
    node->point_count = kept;

    Vec3 mid = vscale(vadd(bmin, bmax), 0.5f);
    uint32_t oct_counts[8] = {0};
    for (uint32_t i = 0; i < rem_count; ++i) {
        const LidarPoint* p = &cloud->raw_points[rem[i]];
        int oct = (p->x >= mid.x ? 1 : 0) | (p->y >= mid.y ? 2 : 0) | (p->z >= mid.z ? 4 : 0);
        oct_counts[oct]++;
    }

    uint32_t oct_off[8] = {0};
    uint32_t sum = 0;
    for (int c = 0; c < 8; ++c) {
        oct_off[c] = sum;
        sum += oct_counts[c];
        oct_counts[c] = 0;
    }

    uint32_t* buckets = (uint32_t*)glorp_malloc((rem_count > 0 ? rem_count : 1) * sizeof(uint32_t));
    for (uint32_t i = 0; i < rem_count; ++i) {
        const LidarPoint* p = &cloud->raw_points[rem[i]];
        int oct = (p->x >= mid.x ? 1 : 0) | (p->y >= mid.y ? 2 : 0) | (p->z >= mid.z ? 4 : 0);
        buckets[oct_off[oct] + oct_counts[oct]++] = rem[i];
    }
    glorp_free(rem);

    for (int c = 0; c < 8; ++c) {
        if (oct_counts[c] == 0) continue;
        Vec3 cmin = v3(
            (c & 1) ? mid.x : bmin.x,
            (c & 2) ? mid.y : bmin.y,
            (c & 4) ? mid.z : bmin.z
        );
        Vec3 cmax = v3(
            (c & 1) ? bmax.x : mid.x,
            (c & 2) ? bmax.y : mid.y,
            (c & 4) ? bmax.z : mid.z
        );
        cloud->nodes[nid].children[c] = build_octree_recursive(
            cloud,
            &buckets[oct_off[c]],
            oct_counts[c],
            cmin,
            cmax,
            (uint8_t)(level + 1),
            spacing * 0.5f
        );
    }

    glorp_free(buckets);
    return nid;
}

void potree_build_lidar_cloud(PotreeCloud* cloud) {
    memset(cloud, 0, sizeof(*cloud));
    generate_lidar_scene(cloud);

    cloud->node_cap = 4096;
    cloud->nodes = (OctreeNode*)glorp_malloc(cloud->node_cap * sizeof(OctreeNode));
    cloud->lod_points = (LidarPoint*)glorp_malloc((cloud->raw_count + 1024) * sizeof(LidarPoint));

    Vec3 bmin = v3(1e9f, 1e9f, 1e9f);
    Vec3 bmax = v3(-1e9f, -1e9f, -1e9f);
    uint32_t* all_idx = (uint32_t*)glorp_malloc(cloud->raw_count * sizeof(uint32_t));
    for (uint32_t i = 0; i < cloud->raw_count; ++i) {
        all_idx[i] = i;
        LidarPoint p = cloud->raw_points[i];
        if (p.x < bmin.x) bmin.x = p.x; if (p.y < bmin.y) bmin.y = p.y; if (p.z < bmin.z) bmin.z = p.z;
        if (p.x > bmax.x) bmax.x = p.x; if (p.y > bmax.y) bmax.y = p.y; if (p.z > bmax.z) bmax.z = p.z;
    }

    float diag = sqrtf((bmax.x - bmin.x) * (bmax.x - bmin.x) + (bmax.y - bmin.y) * (bmax.y - bmin.y) + (bmax.z - bmin.z) * (bmax.z - bmin.z));
    cloud->root_idx = build_octree_recursive(cloud, all_idx, cloud->raw_count, bmin, bmax, 0, diag * 0.045f);
    glorp_free(all_idx);
}
