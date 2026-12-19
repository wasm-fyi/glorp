#include "grasp.h"
#include "xxhash.h"
#include <math.h>

static inline Vec3 v3(float x, float y, float z) { Vec3 r = { x, y, z }; return r; }
static inline Vec3 v3_sub(Vec3 a, Vec3 b) { return v3(a.x - b.x, a.y - b.y, a.z - b.z); }
static inline Vec3 v3_add(Vec3 a, Vec3 b) { return v3(a.x + b.x, a.y + b.y, a.z + b.z); }
static inline Vec3 v3_scale(Vec3 a, float s) { return v3(a.x * s, a.y * s, a.z * s); }
static inline float v3_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return v3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
}
static inline Vec3 v3_norm(Vec3 a) {
    float l = sqrtf(v3_dot(a, a));
    if (l <= 1e-8f) return v3(0.0f, 1.0f, 0.0f);
    return v3_scale(a, 1.0f / l);
}

GraspSampleStats sample_antipodal_grasps(const PointCloudBvh *bvh, uint32_t obj_id) {
    GraspSampleStats st = { 0, 0, 0, 0, 0, -1.0f, 0 };
    const float min_jaw = 0.014f;
    const float max_jaw = 0.082f;
    const float mu = 0.42f;
    const float cos_mu = 1.0f / sqrtf(1.0f + mu * mu); /* ~0.9219 */

    GraspPose *valid = (GraspPose *)glorp_malloc(sizeof(GraspPose) * 256u);
    int32_t status = 0;

    for (uint32_t i = 0; i < bvh->count; i += 2u) {
        Vec3 p1 = bvh->pts[i].pos;
        Vec3 n1 = bvh->pts[i].normal;
        Vec3 ray_dir = v3_scale(n1, -1.0f);

        uint32_t p2_idx = 0;
        float dist = 0.0f;
        if (!bvh_raycast_exit(bvh, p1, ray_dir, i, 0.14f, &p2_idx, &dist)) {
            st.rej_no_exit++;
            continue;
        }

        Vec3 p2 = bvh->pts[p2_idx].pos;
        Vec3 n2 = bvh->pts[p2_idx].normal;
        Vec3 span = v3_sub(p2, p1);
        float width = sqrtf(v3_dot(span, span));
        Vec3 axis = v3_scale(span, 1.0f / (width + 1e-8f));

        /* Friction cone alignment cosines at both contacts */
        float c1 = -v3_dot(n1, axis);
        float c2 = v3_dot(n2, axis);

        /* Sweep back-of-palm clearance box perpendicular to grasp axis */
        Vec3 ref_up = fabsf(axis.y) < 0.85f ? v3(0, 1, 0) : v3(1, 0, 0);
        Vec3 approach = v3_norm(v3_cross(axis, ref_up));
        Vec3 center = v3_scale(v3_add(p1, p2), 0.5f);
        Vec3 palm_center = v3_add(center, v3_scale(approach, 0.045f));
        Vec3 half_palm = v3(0.012f, 0.012f, 0.012f);
        int collides = bvh_check_box_collision(
            bvh, v3_sub(palm_center, half_palm), v3_add(palm_center, half_palm), i, p2_idx
        );

        int32_t mode = (int32_t)((obj_id + i) & 1u);
        float score = grasp_validate_guarded(
            width, min_jaw, max_jaw, c1, c2, cos_mu, collides, (int32_t)i, mode, &status
        );

        if (status == 0) {
            if (st.valid_count < 256u) {
                valid[st.valid_count++] = (GraspPose){ center, axis, approach, width, score };
            }
            if (score > st.best_score) st.best_score = score;
        } else if (status == 1) {
            st.rej_thickness++;
        } else if (status == 2) {
            st.rej_friction++;
        } else {
            st.rej_collision++;
        }
    }

    /* Sort valid grasps descending by score & hash top-16 */
    for (uint32_t i = 1; i < st.valid_count; i++) {
        GraspPose key = valid[i];
        int32_t j = (int32_t)i - 1;
        while (j >= 0 && valid[j].score < key.score) {
            valid[j + 1] = valid[j];
            j--;
        }
        valid[j + 1] = key;
    }

    uint32_t top_n = st.valid_count < 16u ? st.valid_count : 16u;
    st.top_hash = XXH64(valid, sizeof(GraspPose) * top_n, 0x9e3779b97f4a7c15ULL);
    glorp_free(valid);
    return st;
}
