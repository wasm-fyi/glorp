#ifndef POINTNET_HPP
#define POINTNET_HPP

#include <stddef.h>
#include <stdint.h>

inline constexpr int NUM_POINTS  = 256;
inline constexpr int NUM_CLOUDS  = 8;
inline constexpr int NUM_CLASSES = 16;

struct DenseLayer {
    int in_dim;
    int out_dim;
    float *weights; /* [out_dim * in_dim] */
    float *scale;   /* [out_dim] folded BatchNorm gamma / sqrt(var + eps) */
    float *bias;    /* [out_dim] folded bias */
};

struct TNetModel {
    DenseLayer mlp1; /* 3   -> 32  */
    DenseLayer mlp2; /* 32  -> 64  */
    DenseLayer mlp3; /* 64  -> 128 */
    DenseLayer fc1;  /* 128 -> 64  */
    DenseLayer fc2;  /* 64  -> 32  */
    DenseLayer fc3;  /* 32  -> 9   */
};

struct PointNetModel {
    TNetModel tnet;
    DenseLayer bb1;  /* 3   -> 32  */
    DenseLayer bb2;  /* 32  -> 64  */
    DenseLayer bb3;  /* 64  -> 128 */
    DenseLayer bb4;  /* 128 -> 256 */
    DenseLayer cls1; /* 256 -> 128 */
    DenseLayer cls2; /* 128 -> 64  */
    DenseLayer cls3; /* 64  -> 16  */
};

struct PointNetWorkspace {
    float *aligned_pts; /* [NUM_POINTS * 3] */
    float *buf_a;       /* [NUM_POINTS * 256] */
    float *buf_b;       /* [NUM_POINTS * 256] */
    float *pooled_128;  /* [128] */
    float *pooled_256;  /* [256] */
    float *fc_tmp1;     /* [128] */
    float *fc_tmp2;     /* [64]  */
};

DenseLayer make_dense_layer(int in_dim, int out_dim, uint64_t *rng, float gain);
void pointwise_mlp_relu(const DenseLayer &layer, const float *in_pts, int num_pts, float *out_pts);
void global_maxpool_simd(const float *feats, int num_pts, int dim, float *out_vec);
void fc_forward(const DenseLayer &layer, const float *in_vec, float *out_vec, bool apply_relu);

PointNetModel build_pointnet_model(uint64_t seed);
PointNetWorkspace alloc_workspace();
void generate_point_cloud(int shape_id, uint64_t seed, float *pts_xyz);
void tnet_predict_3x3(const TNetModel &tnet, const float *pts_xyz, PointNetWorkspace &ws, float out_mat[9]);
void apply_transform_3x3(const float *in_xyz, int num_pts, const float mat[9], float *out_xyz);
void pointnet_classify(
    const PointNetModel &model,
    const float *pts_xyz,
    PointNetWorkspace &ws,
    float out_tnet[9],
    float out_global_feat[256],
    float out_probs[NUM_CLASSES]
);

#endif
