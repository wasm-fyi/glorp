#include "pointnet.hpp"
#include "glorp_shim.h"
#include <math.h>

static inline float rand_u01(uint64_t *rng) {
    return (float)(glorp_splitmix64(rng) >> 40) * (1.0f / 16777216.0f);
}

PointNetModel build_pointnet_model(uint64_t seed) {
    uint64_t rng = seed;
    PointNetModel m;

    /* T-Net 3x3 spatial transformer */
    m.tnet.mlp1 = make_dense_layer(3, 32, &rng, 1.2f);
    m.tnet.mlp2 = make_dense_layer(32, 64, &rng, 1.2f);
    m.tnet.mlp3 = make_dense_layer(64, 128, &rng, 1.2f);
    m.tnet.fc1  = make_dense_layer(128, 64, &rng, 1.0f);
    m.tnet.fc2  = make_dense_layer(64, 32, &rng, 1.0f);
    m.tnet.fc3  = make_dense_layer(32, 9, &rng, 0.25f);
    /* Bias T-Net final head near identity I_3 */
    for (int i = 0; i < 9; i++) {
        m.tnet.fc3.bias[i] *= 0.1f;
    }
    m.tnet.fc3.bias[0] += 1.0f;
    m.tnet.fc3.bias[4] += 1.0f;
    m.tnet.fc3.bias[8] += 1.0f;

    /* PointNet shared MLP backbone */
    m.bb1 = make_dense_layer(3, 32, &rng, 1.2f);
    m.bb2 = make_dense_layer(32, 64, &rng, 1.2f);
    m.bb3 = make_dense_layer(64, 128, &rng, 1.2f);
    m.bb4 = make_dense_layer(128, 256, &rng, 1.2f);

    /* Classification MLP head */
    m.cls1 = make_dense_layer(256, 128, &rng, 1.0f);
    m.cls2 = make_dense_layer(128, 64, &rng, 1.0f);
    m.cls3 = make_dense_layer(64, NUM_CLASSES, &rng, 0.9f);
    return m;
}

PointNetWorkspace alloc_workspace() {
    PointNetWorkspace ws;
    ws.aligned_pts = (float *)glorp_malloc((size_t)(NUM_POINTS * 3) * sizeof(float));
    ws.buf_a       = (float *)glorp_malloc((size_t)(NUM_POINTS * 256) * sizeof(float));
    ws.buf_b       = (float *)glorp_malloc((size_t)(NUM_POINTS * 256) * sizeof(float));
    ws.pooled_128  = (float *)glorp_malloc(128 * sizeof(float));
    ws.pooled_256  = (float *)glorp_malloc(256 * sizeof(float));
    ws.fc_tmp1     = (float *)glorp_malloc(128 * sizeof(float));
    ws.fc_tmp2     = (float *)glorp_malloc(64 * sizeof(float));
    return ws;
}

void generate_point_cloud(int shape_id, uint64_t seed, float *pts_xyz) {
    uint64_t rng = seed;
    const float two_pi = 6.28318530718f;
    float yaw = rand_u01(&rng) * two_pi;
    float cy = cosf(yaw), sy = sinf(yaw);
    float pitch = (rand_u01(&rng) - 0.5f) * 0.7f;
    float cp = cosf(pitch), sp = sinf(pitch);

    for (int i = 0; i < NUM_POINTS; i++) {
        float u = rand_u01(&rng);
        float v = rand_u01(&rng);
        float x = 0.0f, y = 0.0f, z = 0.0f;

        switch (shape_id & 7) {
            case 0: { /* Torus */
                float a = u * two_pi, b = v * two_pi;
                float R = 0.65f, r = 0.28f;
                x = (R + r * cosf(b)) * cosf(a);
                y = (R + r * cosf(b)) * sinf(a);
                z = r * sinf(b);
                break;
            }
            case 1: { /* Sphere */
                float theta = u * two_pi;
                float cz = 2.0f * v - 1.0f;
                float r2 = 1.0f - cz * cz;
                float sz = sqrtf(r2 > 0.0f ? r2 : 0.0f);
                x = sz * cosf(theta);
                y = sz * sinf(theta);
                z = cz;
                break;
            }
            case 2: { /* Cone */
                float theta = u * two_pi;
                float h = v;
                float rad = 0.8f * (1.0f - h);
                x = rad * cosf(theta);
                y = rad * sinf(theta);
                z = h * 1.4f - 0.7f;
                break;
            }
            case 3: { /* Cube faces */
                int face = i % 6;
                float s = u * 1.4f - 0.7f;
                float t = v * 1.4f - 0.7f;
                float d = (face & 1) ? 0.7f : -0.7f;
                if (face < 2) { x = d; y = s; z = t; }
                else if (face < 4) { x = s; y = d; z = t; }
                else { x = s; y = t; z = d; }
                break;
            }
            case 4: { /* Cylinder */
                float theta = u * two_pi;
                x = 0.55f * cosf(theta);
                y = 0.55f * sinf(theta);
                z = v * 1.5f - 0.75f;
                break;
            }
            case 5: { /* Helix */
                float t = (float)i / (float)NUM_POINTS * 4.0f * two_pi;
                x = 0.6f * cosf(t) + (u - 0.5f) * 0.08f;
                y = 0.6f * sinf(t) + (v - 0.5f) * 0.08f;
                z = (float)i / (float)NUM_POINTS * 1.6f - 0.8f;
                break;
            }
            case 6: { /* Octahedron */
                float s1 = u * 2.0f - 1.0f;
                float s2 = v * 2.0f - 1.0f;
                float norm = fabsf(s1) + fabsf(s2) + 0.35f;
                x = s1 / norm;
                y = s2 / norm;
                z = ((i & 1) ? 0.35f : -0.35f) / norm;
                break;
            }
            default: { /* Orthogonal double ring */
                float theta = u * two_pi;
                if (i & 1) {
                    x = 0.75f * cosf(theta);
                    y = 0.75f * sinf(theta);
                    z = (v - 0.5f) * 0.06f;
                } else {
                    x = 0.75f * cosf(theta);
                    y = (v - 0.5f) * 0.06f;
                    z = 0.75f * sinf(theta);
                }
                break;
            }
        }

        /* Rotate + add small sensor jitter */
        float xr = cy * x - sy * y;
        float yr = sy * x + cy * y;
        float zr = z;
        float xp = xr;
        float yp = cp * yr - sp * zr;
        float zp = sp * yr + cp * zr;

        pts_xyz[i * 3 + 0] = xp + (rand_u01(&rng) - 0.5f) * 0.02f;
        pts_xyz[i * 3 + 1] = yp + (rand_u01(&rng) - 0.5f) * 0.02f;
        pts_xyz[i * 3 + 2] = zp + (rand_u01(&rng) - 0.5f) * 0.02f;
    }
}

void tnet_predict_3x3(const TNetModel &tnet, const float *pts_xyz, PointNetWorkspace &ws, float out_mat[9]) {
    pointwise_mlp_relu(tnet.mlp1, pts_xyz, NUM_POINTS, ws.buf_a);
    pointwise_mlp_relu(tnet.mlp2, ws.buf_a, NUM_POINTS, ws.buf_b);
    pointwise_mlp_relu(tnet.mlp3, ws.buf_b, NUM_POINTS, ws.buf_a);

    global_maxpool_simd(ws.buf_a, NUM_POINTS, 128, ws.pooled_128);

    fc_forward(tnet.fc1, ws.pooled_128, ws.fc_tmp2, true);
    fc_forward(tnet.fc2, ws.fc_tmp2, ws.fc_tmp1, true);
    fc_forward(tnet.fc3, ws.fc_tmp1, out_mat, false);
}

void apply_transform_3x3(const float *in_xyz, int num_pts, const float mat[9], float *out_xyz) {
    for (int p = 0; p < num_pts; p++) {
        float x = in_xyz[p * 3 + 0];
        float y = in_xyz[p * 3 + 1];
        float z = in_xyz[p * 3 + 2];
        out_xyz[p * 3 + 0] = x * mat[0] + y * mat[1] + z * mat[2];
        out_xyz[p * 3 + 1] = x * mat[3] + y * mat[4] + z * mat[5];
        out_xyz[p * 3 + 2] = x * mat[6] + y * mat[7] + z * mat[8];
    }
}

void pointnet_classify(
    const PointNetModel &model,
    const float *pts_xyz,
    PointNetWorkspace &ws,
    float out_tnet[9],
    float out_global_feat[256],
    float out_probs[NUM_CLASSES]
) {
    tnet_predict_3x3(model.tnet, pts_xyz, ws, out_tnet);
    apply_transform_3x3(pts_xyz, NUM_POINTS, out_tnet, ws.aligned_pts);

    pointwise_mlp_relu(model.bb1, ws.aligned_pts, NUM_POINTS, ws.buf_a);
    pointwise_mlp_relu(model.bb2, ws.buf_a, NUM_POINTS, ws.buf_b);
    pointwise_mlp_relu(model.bb3, ws.buf_b, NUM_POINTS, ws.buf_a);
    pointwise_mlp_relu(model.bb4, ws.buf_a, NUM_POINTS, ws.buf_b);

    global_maxpool_simd(ws.buf_b, NUM_POINTS, 256, out_global_feat);

    fc_forward(model.cls1, out_global_feat, ws.fc_tmp1, true);
    fc_forward(model.cls2, ws.fc_tmp1, ws.fc_tmp2, true);
    fc_forward(model.cls3, ws.fc_tmp2, out_probs, false);

    /* Numerically stable softmax */
    float max_l = out_probs[0];
    for (int c = 1; c < NUM_CLASSES; c++) {
        if (out_probs[c] > max_l) max_l = out_probs[c];
    }
    float sum_e = 0.0f;
    for (int c = 0; c < NUM_CLASSES; c++) {
        float e = expf(out_probs[c] - max_l);
        out_probs[c] = e;
        sum_e += e;
    }
    float inv_s = 1.0f / sum_e;
    for (int c = 0; c < NUM_CLASSES; c++) {
        out_probs[c] *= inv_s;
    }
}
