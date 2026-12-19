#include "grasp.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    for (uint32_t obj = 0; obj < 3u; obj++) {
        PointCloudBvh bvh;
        synthesize_object_cloud(obj, &bvh);
        estimate_cloud_normals(&bvh);
        build_point_bvh(&bvh);

        GraspSampleStats st = sample_antipodal_grasps(&bvh, obj);

        h = glorp_fnv1a64_u64(h, bvh.count);
        h = glorp_fnv1a64_u64(h, bvh.node_count);
        h = glorp_fnv1a64_u64(h, st.valid_count);
        h = glorp_fnv1a64_u64(h, st.rej_thickness);
        h = glorp_fnv1a64_u64(h, st.rej_friction);
        h = glorp_fnv1a64_u64(h, st.rej_collision);
        h = glorp_fnv1a64_u64(h, st.rej_no_exit);
        h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(st.best_score * 10000.0f));
        h = glorp_fnv1a64_u64(h, st.top_hash);

        glorp_free(bvh.nodes);
        glorp_free(bvh.indices);
        glorp_free(bvh.pts);
    }
    return h;
}
