package main

GicpResult :: struct {
	pose:       SE3,
	final_cost: f32,
	iters:      i32,
	inliers:    i32,
}

align_gicp :: proc "contextless" (
	src_pts: []Vec3,
	src_covs: []Mat3,
	src_count: i32,
	tgt_pts: []Vec3,
	tgt_covs: []Mat3,
	tgt_tree: ^KdTree,
	init_pose: SE3,
	max_corr_dist: f32,
	max_iters: i32,
) -> GicpResult {
	pose := init_pose
	max_d2 := max_corr_dist * max_corr_dist
	huber_k: f32 = 0.45
	lambda: f32 = 1e-3

	last_cost: f32 = 1e9
	iters_done: i32 = 0
	inliers_last: i32 = 0

	for iter in 0 ..< max_iters {
		iters_done = iter + 1
		H: Mat6
		b: Vec6
		total_cost: f32 = 0.0
		inliers: i32 = 0

		for i in 0 ..< src_count {
			p_rot := mat3_vec(pose.R, src_pts[i])
			p_tx := p_rot + pose.t

			q_idx, d2 := kd_nearest(tgt_tree, tgt_pts, p_tx)
			if q_idx < 0 || d2 > max_d2 {
				continue
			}

			// M = C_q + R * C_p * R^T
			RCp := mat3_mul(pose.R, src_covs[i])
			RCpRt := mat3_mul_transpose_right(RCp, pose.R)
			M: Mat3
			for r in 0 ..< 3 {
				for c in 0 ..< 3 {
					M[r][c] = tgt_covs[q_idx][r][c] + RCpRt[r][c]
				}
			}

			W, ok := invert_3x3_sym(M)
			if !ok do continue

			res := tgt_pts[q_idx] - p_tx
			W_res := mat3_vec(W, res)
			maha2 := dot3(res, W_res)

			// Huber robust weight on Mahalanobis residual
			maha := sqrt_f32(maha2)
			weight: f32 = 1.0
			if maha > huber_k {
				weight = huber_k / maha
			}
			total_cost += weight * maha2
			inliers += 1

			// Jacobian of r(xi) = q - exp(xi)*p' w.r.t. left perturbation delta_xi = [rho, phi]:
			// dr/d(rho) = -I_3, dr/d(phi) = [p_tx]_x => J = [ I_3 | -[p_tx]_x ] for res = q - p_tx
			px_skew := skew3(p_tx)
			J: [3][6]f32
			for r in 0 ..< 3 {
				J[r][r] = 1.0
				J[r][3] = -px_skew[r][0]
				J[r][4] = -px_skew[r][1]
				J[r][5] = -px_skew[r][2]
			}

			// Accumulate H += weight * J^T * W * J, b += weight * J^T * W * res
			WJ: [3][6]f32
			for r in 0 ..< 3 {
				for c in 0 ..< 6 {
					WJ[r][c] = W[r][0] * J[0][c] + W[r][1] * J[1][c] + W[r][2] * J[2][c]
				}
			}

			for r in 0 ..< 6 {
				b[r] += weight * (J[0][r] * W_res[0] + J[1][r] * W_res[1] + J[2][r] * W_res[2])
				for c in r ..< 6 {
					v := weight * (J[0][r] * WJ[0][c] + J[1][r] * WJ[1][c] + J[2][r] * WJ[2][c])
					H[r][c] += v
					H[c][r] += v
				}
			}
		}

		inliers_last = inliers
		if inliers < 12 do break

		// Levenberg-Marquardt damping
		for d in 0 ..< 6 {
			H[d][d] += lambda * (1.0 + H[d][d])
		}

		delta, solved := solve_6x6(H, b)
		if !solved {
			lambda *= 4.0
			continue
		}

		step_norm2 := dot3(Vec3{delta[0], delta[1], delta[2]}, Vec3{delta[0], delta[1], delta[2]}) +
			dot3(Vec3{delta[3], delta[4], delta[5]}, Vec3{delta[3], delta[4], delta[5]})

		upd := exp_se3(delta)
		pose = se3_compose(upd, pose)

		if total_cost < last_cost {
			lambda *= 0.7
			if lambda < 1e-5 do lambda = 1e-5
		} else {
			lambda *= 2.5
		}
		last_cost = total_cost

		if step_norm2 < 1e-8 do break
	}

	return GicpResult{
		pose = pose,
		final_cost = last_cost,
		iters = iters_done,
		inliers = inliers_last,
	}
}
