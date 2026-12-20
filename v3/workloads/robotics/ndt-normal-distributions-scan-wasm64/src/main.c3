module main;
import math3d;
import voxel_grid;
import lidar_sim;
import ndt_solver;

const int MAP_POINTS = 3200;
const int SCAN_POINTS = 560;
const int NUM_FRAMES = 5;

// Static workspaces (reset cleanly every benchmark() invocation for 100% idempotency)
VoxelGrid g_coarse_grid;
VoxelGrid g_fine_grid;
Point3[SCAN_POINTS] g_scan_buf;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    return (h ^ v) * 1099511628211uL;
}

fn ulong hash_pose(ulong h, Pose6 p)
{
    // Quantize pose to 0.1 mm / 0.1 mrad for bit-exact cross-engine digest
    h = fnv1a_u64(h, (ulong)(long)(p.tx * 10000.0));
    h = fnv1a_u64(h, (ulong)(long)(p.ty * 10000.0));
    h = fnv1a_u64(h, (ulong)(long)(p.tz * 10000.0));
    h = fnv1a_u64(h, (ulong)(long)(p.rx * 10000.0));
    h = fnv1a_u64(h, (ulong)(long)(p.ry * 10000.0));
    h = fnv1a_u64(h, (ulong)(long)(p.rz * 10000.0));
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    // 1. Build multi-resolution 3D-NDT voxel Gaussian maps (coarse 2.0m + fine 1.0m)
    voxel_grid::grid_reset(&g_coarse_grid, 2.0);
    voxel_grid::grid_reset(&g_fine_grid, 1.0);

    ulong map_rng = 0x4E44545F_3344_2026uL;
    for (int i = 0; i < MAP_POINTS; i++)
    {
        Point3 pt = lidar_sim::sample_urban_scene(i, MAP_POINTS, &map_rng, 0.02);
        voxel_grid::grid_insert_point(&g_coarse_grid, pt.x, pt.y, pt.z);
        voxel_grid::grid_insert_point(&g_fine_grid, pt.x, pt.y, pt.z);
    }

    voxel_grid::grid_finalize(&g_coarse_grid);
    voxel_grid::grid_finalize(&g_fine_grid);

    if (g_coarse_grid.valid_voxels < 40 || g_fine_grid.valid_voxels < 120)
    {
        return 0xDEAD0001uL;
    }

    // 2. Ground-truth SE(3) vehicle odometry frames (translations up to 0.75m, rotations up to 0.10 rad)
    Pose6[NUM_FRAMES] gt_poses = {
        {  0.42, -0.31,  0.08,  0.025, -0.020,  0.065 },
        { -0.55,  0.38, -0.09, -0.030,  0.028, -0.075 },
        {  0.64,  0.29,  0.11,  0.018,  0.032,  0.085 },
        { -0.38, -0.46,  0.06, -0.022, -0.019, -0.055 },
        {  0.51, -0.22, -0.07,  0.031, -0.024,  0.072 }
    };

    ulong acc = 14695981039346656037uL;
    acc = fnv1a_u64(acc, (ulong)g_coarse_grid.valid_voxels);
    acc = fnv1a_u64(acc, (ulong)g_fine_grid.valid_voxels);

    for (int f = 0; f < NUM_FRAMES; f++)
    {
        Pose6 gt = gt_poses[f];
        ulong scan_seed = 0x5343414E_00000000uL ^ ((ulong)(f + 1) * 0x9E3779B97F4A7C15uL);
        lidar_sim::generate_target_scan(&g_scan_buf[0], SCAN_POINTS, gt, scan_seed);

        // Start from identity pose (zero prior) and run 2-stage coarse-to-fine 3D-NDT registration
        Pose6 zero_pose = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 };
        NdtResult coarse_res = ndt_solver::ndt_optimize_level(
            &g_coarse_grid, &g_scan_buf[0], SCAN_POINTS, zero_pose, 14
        );
        NdtResult fine_res = ndt_solver::ndt_optimize_level(
            &g_fine_grid, &g_scan_buf[0], SCAN_POINTS, coarse_res.pose, 18
        );

        // Verify SE(3) registration converged accurately to ground truth
        double dt_x = fine_res.pose.tx - gt.tx;
        double dt_y = fine_res.pose.ty - gt.ty;
        double dt_z = fine_res.pose.tz - gt.tz;
        double trans_err = math3d::sqrt_d(dt_x * dt_x + dt_y * dt_y + dt_z * dt_z);

        double dr_x = fine_res.pose.rx - gt.rx;
        double dr_y = fine_res.pose.ry - gt.ry;
        double dr_z = fine_res.pose.rz - gt.rz;
        double rot_err = math3d::sqrt_d(dr_x * dr_x + dr_y * dr_y + dr_z * dr_z);

        if (trans_err > 0.12 || rot_err > 0.03 || fine_res.score <= 10.0)
        {
            return 0xDEAD0010uL + (ulong)f;
        }

        acc = hash_pose(acc, fine_res.pose);
        acc = fnv1a_u64(acc, (ulong)(long)(fine_res.score * 100.0));
        acc = fnv1a_u64(acc, (ulong)coarse_res.iterations);
        acc = fnv1a_u64(acc, (ulong)fine_res.iterations);
        acc = fnv1a_u64(acc, (ulong)fine_res.valid_correspondences);
    }

    return acc;
}
