module voxel_grid;
import math3d;

const int MAX_BUCKETS = 4096;
const int BUCKET_MASK = 4095;

struct NdtVoxel
{
    int ix;
    int iy;
    int iz;
    int count;
    int state; // 0 = empty, 1 = accumulating, 2 = valid Gaussian
    double[3] sum;
    double[9] sum_xx;
    double[3] mean;
    double[9] inv_cov;
    // SIMD128-packed single-precision mean and rows of inverse covariance
    float[<4>] mean_f;
    float[<4>] ic0_f;
    float[<4>] ic1_f;
    float[<4>] ic2_f;
}

struct VoxelGrid
{
    double resolution;
    double inv_res;
    int occupied_voxels;
    int valid_voxels;
    int total_points;
    NdtVoxel[MAX_BUCKETS] buckets;
}

fn uint hash_coord(int ix, int iy, int iz) @inline
{
    uint h = (uint)ix * 73856093u ^ (uint)iy * 19349663u ^ (uint)iz * 83492791u;
    h ^= h >> 16;
    return h & (uint)BUCKET_MASK;
}

fn void grid_reset(VoxelGrid* g, double resolution)
{
    g.resolution = resolution;
    g.inv_res = 1.0 / resolution;
    g.occupied_voxels = 0;
    g.valid_voxels = 0;
    g.total_points = 0;
    for (int i = 0; i < MAX_BUCKETS; i++)
    {
        g.buckets[i].state = 0;
        g.buckets[i].count = 0;
    }
}

fn void grid_insert_point(VoxelGrid* g, double x, double y, double z)
{
    int ix = math3d::floor_i(x * g.inv_res);
    int iy = math3d::floor_i(y * g.inv_res);
    int iz = math3d::floor_i(z * g.inv_res);

    uint slot = hash_coord(ix, iy, iz);
    for (int probe = 0; probe < 64; probe++)
    {
        NdtVoxel* v = &g.buckets[slot];
        if (v.state == 0)
        {
            v.ix = ix;
            v.iy = iy;
            v.iz = iz;
            v.count = 1;
            v.state = 1;
            v.sum[0] = x;
            v.sum[1] = y;
            v.sum[2] = z;
            v.sum_xx[0] = x * x; v.sum_xx[1] = x * y; v.sum_xx[2] = x * z;
            v.sum_xx[3] = y * x; v.sum_xx[4] = y * y; v.sum_xx[5] = y * z;
            v.sum_xx[6] = z * x; v.sum_xx[7] = z * y; v.sum_xx[8] = z * z;
            g.occupied_voxels++;
            g.total_points++;
            return;
        }
        if (v.ix == ix && v.iy == iy && v.iz == iz)
        {
            v.count++;
            v.sum[0] += x;
            v.sum[1] += y;
            v.sum[2] += z;
            v.sum_xx[0] += x * x; v.sum_xx[1] += x * y; v.sum_xx[2] += x * z;
            v.sum_xx[3] += y * x; v.sum_xx[4] += y * y; v.sum_xx[5] += y * z;
            v.sum_xx[6] += z * x; v.sum_xx[7] += z * y; v.sum_xx[8] += z * z;
            g.total_points++;
            return;
        }
        slot = (slot + 1u) & (uint)BUCKET_MASK;
    }
}

/// Finalize voxel means and regularized inverse covariances (Magnusson 2009 Section 6.1).
fn void grid_finalize(VoxelGrid* g)
{
    g.valid_voxels = 0;
    double min_var = 0.0025 * g.resolution * g.resolution;

    for (int i = 0; i < MAX_BUCKETS; i++)
    {
        NdtVoxel* v = &g.buckets[i];
        if (v.state != 1 || v.count < 5) continue;

        double n = (double)v.count;
        double inv_n = 1.0 / n;
        double inv_nm1 = 1.0 / (n - 1.0);

        double mx = v.sum[0] * inv_n;
        double my = v.sum[1] * inv_n;
        double mz = v.sum[2] * inv_n;
        v.mean[0] = mx;
        v.mean[1] = my;
        v.mean[2] = mz;

        double[9] cov;
        cov[0] = (v.sum_xx[0] - n * mx * mx) * inv_nm1;
        cov[1] = (v.sum_xx[1] - n * mx * my) * inv_nm1;
        cov[2] = (v.sum_xx[2] - n * mx * mz) * inv_nm1;
        cov[3] = cov[1];
        cov[4] = (v.sum_xx[4] - n * my * my) * inv_nm1;
        cov[5] = (v.sum_xx[5] - n * my * mz) * inv_nm1;
        cov[6] = cov[2];
        cov[7] = cov[5];
        cov[8] = (v.sum_xx[8] - n * mz * mz) * inv_nm1;

        // Jacobi eigendecomposition & Magnusson eigenvalue clamping (prevents singular flat surfaces)
        double[3] eval;
        double[9] evec;
        math3d::jacobi_eigen_sym3(&cov[0], &eval[0], &evec[0]);

        double max_ev = eval[0];
        if (eval[1] > max_ev) max_ev = eval[1];
        if (eval[2] > max_ev) max_ev = eval[2];
        if (max_ev < min_var) max_ev = min_var;

        double floor_ev = max_ev * 0.02;
        if (floor_ev < min_var) floor_ev = min_var;
        for (int k = 0; k < 3; k++)
        {
            if (eval[k] < floor_ev) eval[k] = floor_ev;
        }

        // Reconstruct regularized covariance = V * diag(eval) * V^T
        double[9] reg_cov;
        for (int r = 0; r < 3; r++)
        {
            for (int c = 0; c < 3; c++)
            {
                reg_cov[r * 3 + c] =
                    evec[r * 3 + 0] * eval[0] * evec[c * 3 + 0] +
                    evec[r * 3 + 1] * eval[1] * evec[c * 3 + 1] +
                    evec[r * 3 + 2] * eval[2] * evec[c * 3 + 2];
            }
        }

        if (!math3d::invert_sym3(&reg_cov[0], &v.inv_cov[0])) continue;

        v.mean_f = { (float)mx, (float)my, (float)mz, 0.0f };
        v.ic0_f = { (float)v.inv_cov[0], (float)v.inv_cov[1], (float)v.inv_cov[2], 0.0f };
        v.ic1_f = { (float)v.inv_cov[3], (float)v.inv_cov[4], (float)v.inv_cov[5], 0.0f };
        v.ic2_f = { (float)v.inv_cov[6], (float)v.inv_cov[7], (float)v.inv_cov[8], 0.0f };
        v.state = 2;
        g.valid_voxels++;
    }
}

fn NdtVoxel* grid_lookup(VoxelGrid* g, int ix, int iy, int iz) @inline
{
    uint slot = hash_coord(ix, iy, iz);
    for (int probe = 0; probe < 64; probe++)
    {
        NdtVoxel* v = &g.buckets[slot];
        if (v.state == 0) return null;
        if (v.ix == ix && v.iy == iy && v.iz == iz)
        {
            return (v.state == 2) ? v : null;
        }
        slot = (slot + 1u) & (uint)BUCKET_MASK;
    }
    return null;
}
