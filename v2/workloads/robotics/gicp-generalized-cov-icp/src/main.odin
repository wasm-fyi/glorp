package main

g_src_pts: [MAX_POINTS]Vec3
g_tgt_pts: [MAX_POINTS]Vec3
g_src_covs: [MAX_POINTS]Mat3
g_tgt_covs: [MAX_POINTS]Mat3
g_src_tree: KdTree
g_tgt_tree: KdTree

fnv1a64 :: proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

quant_f32 :: proc "contextless" (h: u64, x, scale: f32) -> u64 {
	s := x * scale
	if s > 2147483000.0 do s = 2147483000.0
	if s < -2147483000.0 do s = -2147483000.0
	q := i32(s)
	return fnv1a64(h, u64(u32(q)))
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	hash: u64 = 14695981039346656037

	// Three consecutive LiDAR scan-to-scan GICP registrations
	true_twists := [3]Vec6{
		{0.38, -0.24, 0.08, 0.03, -0.04, 0.14},
		{-0.29, 0.31, -0.05, -0.02, 0.03, -0.11},
		{0.44, 0.19, 0.06, 0.04, 0.02, 0.18},
	}

	for scan in 0 ..< 3 {
		gt_pose := exp_se3(true_twists[scan])
		id_pose := SE3{R = mat3_identity(), t = Vec3{0, 0, 0}}

		n_tgt := generate_lidar_scene(g_tgt_pts[:], 0x1122334455667788 + u64(scan) * 97, id_pose, 0.015)
		n_src := generate_lidar_scene(g_src_pts[:], 0x99AABBCCDDEEFF01 + u64(scan) * 131, gt_pose, 0.020)

		kd_build(&g_tgt_tree, g_tgt_pts[:], n_tgt)
		kd_build(&g_src_tree, g_src_pts[:], n_src)

		compute_planar_covariances(g_tgt_pts[:], &g_tgt_tree, n_tgt, g_tgt_covs[:], 0.0025)
		compute_planar_covariances(g_src_pts[:], &g_src_tree, n_src, g_src_covs[:], 0.0025)

		// Initial odometry prior slightly off from inverse ground-truth
		inv_twist := Vec6{
			-true_twists[scan][0] * 0.72,
			-true_twists[scan][1] * 0.72,
			-true_twists[scan][2] * 0.72,
			-true_twists[scan][3] * 0.72,
			-true_twists[scan][4] * 0.72,
			-true_twists[scan][5] * 0.72,
		}
		init_guess := exp_se3(inv_twist)

		res := align_gicp(
			g_src_pts[:], g_src_covs[:], n_src,
			g_tgt_pts[:], g_tgt_covs[:], &g_tgt_tree,
			init_guess, 1.8, 16,
		)

		for r in 0 ..< 3 {
			hash = quant_f32(hash, res.pose.t[r], 10000.0)
			for c in 0 ..< 3 {
				hash = quant_f32(hash, res.pose.R[r][c], 10000.0)
			}
		}
		hash = quant_f32(hash, res.final_cost, 1000.0)
		hash = fnv1a64(hash, u64(res.iters))
		hash = fnv1a64(hash, u64(res.inliers))
	}

	return hash;
}
