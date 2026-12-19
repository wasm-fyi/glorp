package main

MAX_JOINTS   :: 32
MAX_CONTACTS :: 256

JointKind :: enum u8 {
	BallSocket = 0,
	Hinge      = 1,
	SoftTether = 2,
}

JointConstraint :: struct {
	kind:          JointKind,
	body_a:        i32,
	body_b:        i32, // -1 means world anchor
	local_a:       Vec3,
	local_b:       Vec3,
	axis_a:        Vec3, // for Hinge
	axis_b:        Vec3,
	rest_len:      f32,  // for SoftTether
	compliance:    f32,
	ang_comp:      f32,
	lambda_pos:    f32,
	lambda_ang:    f32,
}

ContactConstraint :: struct {
	body_a:     i32,
	body_b:     i32, // -1 means ground plane y=0
	local_a:    Vec3,
	local_b:    Vec3,
	normal:     Vec3, // from B toward A
	pen:        f32,
	friction:   f32,
	restitution: f32,
	lambda_n:   f32,
	lambda_t:   f32,
	pre_vn:     f32,
}

solve_joint_xpbd :: proc "contextless" (bodies: ^[MAX_BODIES]RigidBody, j: ^JointConstraint, inv_dt2: f32) {
	bA := &bodies[j.body_a]
	rA := quat_rotate_vec(bA.rot, j.local_a)
	pA := bA.pos + rA

	rB := Vec3{0, 0, 0}
	pB := j.local_b
	bB: ^RigidBody = nil
	if j.body_b >= 0 {
		bB = &bodies[j.body_b]
		rB = quat_rotate_vec(bB.rot, j.local_b)
		pB = bB.pos + rB
	}

	delta := pA - pB
	dist := v3_len(delta)
	alpha := j.compliance * inv_dt2

	if j.kind == .SoftTether {
		if dist > j.rest_len && dist > 1e-6 {
			dir := delta * (f32(1.0) / dist)
			C := dist - j.rest_len
			wA := body_generalized_inv_mass(bA, rA, dir)
			wB := body_generalized_inv_mass(bB, rB, dir) if bB != nil else f32(0)
			w_sum := wA + wB
			if w_sum + alpha > 1e-9 {
				dlam := -(C + alpha * j.lambda_pos) / (w_sum + alpha)
				j.lambda_pos += dlam
				p_vec := dir * dlam
				body_apply_pos_corr(bA, p_vec, rA, 1.0)
				if bB != nil {
					body_apply_pos_corr(bB, p_vec, rB, -1.0)
				}
			}
		}
		return
	}

	// Positional attachment (BallSocket or Hinge anchor)
	if dist > 1e-7 {
		dir := delta * (f32(1.0) / dist)
		wA := body_generalized_inv_mass(bA, rA, dir)
		wB := body_generalized_inv_mass(bB, rB, dir) if bB != nil else f32(0)
		w_sum := wA + wB
		if w_sum + alpha > 1e-9 {
			dlam := -(dist + alpha * j.lambda_pos) / (w_sum + alpha)
			j.lambda_pos += dlam
			p_vec := dir * dlam
			body_apply_pos_corr(bA, p_vec, rA, 1.0)
			if bB != nil {
				body_apply_pos_corr(bB, p_vec, rB, -1.0)
			}
		}
	}

	// Hinge angular axis alignment: align world axis_a with world axis_b
	if j.kind == .Hinge {
		axA := v3_norm(quat_rotate_vec(bA.rot, j.axis_a))
		axB := v3_norm(quat_rotate_vec(bB.rot, j.axis_b)) if bB != nil else j.axis_b
		err_vec := v3_cross(axA, axB)
		err_len := v3_len(err_vec)
		if err_len > 1e-6 {
			axis := err_vec * (f32(1.0) / err_len)
			w_angA := body_angular_inv_mass(bA, axis)
			w_angB := body_angular_inv_mass(bB, axis) if bB != nil else f32(0)
			a_alpha := j.ang_comp * inv_dt2
			w_sum := w_angA + w_angB
			if w_sum + a_alpha > 1e-9 {
				dlam := -(-err_len + a_alpha * j.lambda_ang) / (w_sum + a_alpha)
				j.lambda_ang += dlam
				// Rotate A toward B (+err_vec) and B toward A (-err_vec)
				tau := err_vec * (f32(1.0) / err_len) * (-dlam)
				body_apply_ang_corr(bA, tau, 1.0)
				if bB != nil {
					body_apply_ang_corr(bB, tau, -1.0)
				}
			}
		}
	}
}

solve_contact_xpbd :: proc "contextless" (bodies: ^[MAX_BODIES]RigidBody, c: ^ContactConstraint, inv_dt2: f32) {
	bA := &bodies[c.body_a]
	rA := quat_rotate_vec(bA.rot, c.local_a)
	pA := bA.pos + rA

	rB := Vec3{0, 0, 0}
	pB := c.local_b
	bB: ^RigidBody = nil
	if c.body_b >= 0 {
		bB = &bodies[c.body_b]
		rB = quat_rotate_vec(bB.rot, c.local_b)
		pB = bB.pos + rB
	}

	// Signed normal penetration (d < 0 means penetrating)
	d := v3_dot(pA - pB, c.normal)
	if d >= 0 {
		return
	}

	alpha := f32(1e-7) * inv_dt2
	wA := body_generalized_inv_mass(bA, rA, c.normal)
	wB := body_generalized_inv_mass(bB, rB, c.normal) if bB != nil else f32(0)
	w_sum := wA + wB
	if w_sum + alpha < 1e-9 {
		return
	}

	dlam := -(d + alpha * c.lambda_n) / (w_sum + alpha)
	old_lam := c.lambda_n
	new_lam := maxf(0, old_lam + dlam)
	delta_lam := new_lam - old_lam
	c.lambda_n = new_lam

	if delta_lam != 0 {
		p_vec := c.normal * delta_lam
		body_apply_pos_corr(bA, p_vec, rA, 1.0)
		if bB != nil {
			body_apply_pos_corr(bB, p_vec, rB, -1.0)
		}
	}

	// Static/positional Coulomb friction from positional slip since prev_pos/prev_rot
	rA_cur := quat_rotate_vec(bA.rot, c.local_a)
	pA_cur := bA.pos + rA_cur
	pA_prev := bA.prev_pos + quat_rotate_vec(bA.prev_rot, c.local_a)
	dp := pA_cur - pA_prev

	if bB != nil {
		rB_cur := quat_rotate_vec(bB.rot, c.local_b)
		pB_cur := bB.pos + rB_cur
		pB_prev := bB.prev_pos + quat_rotate_vec(bB.prev_rot, c.local_b)
		dp = dp - (pB_cur - pB_prev)
	}

	dp_t := dp - c.normal * v3_dot(dp, c.normal)
	t_len := v3_len(dp_t)
	if t_len > 1e-6 && c.lambda_n > 0 {
		t_dir := dp_t * (f32(1.0) / t_len)
		wtA := body_generalized_inv_mass(bA, rA_cur, t_dir)
		wtB := body_generalized_inv_mass(bB, quat_rotate_vec(bB.rot, c.local_b), t_dir) if bB != nil else f32(0)
		wt_sum := wtA + wtB
		if wt_sum > 1e-9 {
			dlam_t := -t_len / wt_sum
			max_f := c.friction * c.lambda_n
			// Static friction clamp: |lambda_t| <= mu * lambda_n
			if absf(c.lambda_t + dlam_t) <= max_f {
				c.lambda_t += dlam_t
				p_fric := t_dir * dlam_t
				body_apply_pos_corr(bA, p_fric, rA_cur, 1.0)
				if bB != nil {
					body_apply_pos_corr(bB, p_fric, quat_rotate_vec(bB.rot, c.local_b), -1.0)
				}
			}
		}
	}
}
