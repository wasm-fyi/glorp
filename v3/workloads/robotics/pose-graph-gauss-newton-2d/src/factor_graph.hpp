#ifndef POSE_GRAPH_FACTOR_GRAPH_HPP
#define POSE_GRAPH_FACTOR_GRAPH_HPP

#include "se2.hpp"

namespace slam2d {

static constexpr int32_t MAX_POSES = 200;
static constexpr int32_t MAX_DOFS = MAX_POSES * 3;
static constexpr int32_t MAX_FACTORS = 640;

enum FactorKind : int32_t {
    FACTOR_ODOM = 0,
    FACTOR_LOOP = 1
};

struct EdgeFactor {
    int32_t i;
    int32_t j;
    int32_t kind;
    double meas_x;
    double meas_y;
    double meas_th;
    double info[3];       /* diagonal information (1/var_x, 1/var_y, 1/var_th) */
    double huber_delta;   /* <= 0 means pure quadratic */
};

/* Flat edge descriptor passed to WasmGC factor graph module (48 bytes) */
struct GcEdgeDesc {
    int32_t i;
    int32_t j;
    int32_t kind;
    int32_t pad;
    double meas_x;
    double meas_y;
    double meas_th;
    double info_x;
    double info_y;
    double info_th;
};

struct SparseCSC {
    int32_t n;
    int32_t nnz;
    int32_t *col_ptr;   /* n + 1 */
    int32_t *row_idx;   /* nnz */
    double *values;     /* nnz */
};

struct LDLTFactor {
    int32_t n;
    int32_t *perm;      /* new_idx -> old_idx (block-ordered * 3) */
    int32_t *inv_perm;  /* old_idx -> new_idx */
    int32_t *etree;     /* elimination tree parent array */
    int32_t *l_col_ptr; /* n + 1 */
    int32_t *l_row_idx; /* nnz_L */
    double *l_val;      /* nnz_L */
    double *d_val;      /* n */
    int32_t nnz_l;
};

struct PoseGraph {
    int32_t n_poses;
    int32_t n_factors;
    Pose2 *poses;
    Pose2 *gt_poses;
    EdgeFactor *factors;
    double total_chi2;
    double initial_chi2;
    uint32_t loop_closures;
};

void build_multikm_slam_graph(PoseGraph &g, uint64_t seed);
double evaluate_chi2(const PoseGraph &g);
void assemble_normal_equations(const PoseGraph &g, SparseCSC &H, double *rhs);

bool compute_amd_pose_ordering(const PoseGraph &g, int32_t *pose_perm, int32_t *pose_inv_perm);
bool solve_sparse_ldlt(const SparseCSC &H, const int32_t *pose_perm, const int32_t *pose_inv_perm,
                       const double *rhs, double *dx, LDLTFactor &out_factor);
void free_sparse_csc(SparseCSC &H);
void free_ldlt_factor(LDLTFactor &F);

} // namespace slam2d

extern "C" {
void gc_slam_reset(void);
void gc_slam_load_graph(const double *poses_xyz, int32_t n_poses,
                        const slam2d::GcEdgeDesc *edges, int32_t n_edges);
uint64_t gc_slam_eval_residuals(const double *poses_xyz, int32_t n_poses);
uint64_t gc_slam_elim_tree_energy(const int32_t *parent_ptr, const double *diag_ptr, int32_t n_dofs);
}

#endif
