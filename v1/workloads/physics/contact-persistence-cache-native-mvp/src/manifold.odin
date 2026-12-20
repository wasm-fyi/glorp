package main

import "core:simd"

F32x4 :: simd.f32x4

BREAK_THRESHOLD :: 0.025
DRIFT_THRESHOLD_SQ :: 0.0016 // 0.04m tangential drift
MATCH_THRESHOLD_SQ :: 0.0009 // 0.03m local match

BodyPose :: struct {
	pos: F32x4, // (x, y, z, 0)
	rot: F32x4, // (x, y, z, w)
}

ManifoldPoint :: struct {
	local_a: F32x4,
	local_b: F32x4,
	world_a: F32x4,
	world_b: F32x4,
	normal_impulse: f32,
	tangent1_impulse: f32,
	tangent2_impulse: f32,
	depth: f32,
	feature_id: u32,
	life_frames: u16,
}

PersistentManifold :: struct {
	key: u64,
	normal: F32x4,
	pts: [4]ManifoldPoint,
	point_count: i32,
	last_frame: u32,
	state: u8, // 0 = empty, 1 = occupied, 2 = tombstone
}

vec3 :: #force_inline proc "contextless" (x, y, z: f32) -> F32x4 {
	return F32x4{x, y, z, 0}
}

dot3 :: #force_inline proc "contextless" (a, b: F32x4) -> f32 {
	p := a * b
	arr := simd.to_array(p)
	return arr[0] + arr[1] + arr[2]
}

cross3 :: #force_inline proc "contextless" (a, b: F32x4) -> F32x4 {
	aa := simd.to_array(a)
	ba := simd.to_array(b)
	return F32x4{
		aa[1] * ba[2] - aa[2] * ba[1],
		aa[2] * ba[0] - aa[0] * ba[2],
		aa[0] * ba[1] - aa[1] * ba[0],
		0,
	}
}

rotate_vec :: #force_inline proc "contextless" (q: F32x4, v: F32x4) -> F32x4 {
	qa := simd.to_array(q)
	u := F32x4{qa[0], qa[1], qa[2], 0}
	s := qa[3]
	uv := dot3(u, v)
	uu := dot3(u, u)
	return u * F32x4(2.0 * uv) + v * F32x4(s * s - uu) + cross3(u, v) * F32x4(2.0 * s)
}

transform_point :: #force_inline proc "contextless" (pose: ^BodyPose, local_p: F32x4) -> F32x4 {
	return pose.pos + rotate_vec(pose.rot, local_p)
}

refresh_and_prune_manifold :: proc "contextless" (
	m: ^PersistentManifold,
	pose_a: ^BodyPose,
	pose_b: ^BodyPose,
) -> u32 {
	pruned: u32 = 0
	i := i32(0)
	for i < m.point_count {
		pt := &m.pts[i]
		pt.world_a = transform_point(pose_a, pt.local_a)
		pt.world_b = transform_point(pose_b, pt.local_b)

		delta := pt.world_b - pt.world_a
		sep := dot3(delta, m.normal)
		pt.depth = -sep

		tangent_vec := delta - m.normal * F32x4(sep)
		drift_sq := dot3(tangent_vec, tangent_vec)

		if sep > BREAK_THRESHOLD || drift_sq > DRIFT_THRESHOLD_SQ {
			last := m.point_count - 1
			if i != last {
				m.pts[i] = m.pts[last]
			}
			m.point_count -= 1
			pruned += 1
		} else {
			pt.life_frames += 1
			i += 1
		}
	}
	return pruned
}

area_score_4 :: #force_inline proc "contextless" (p0, p1, p2, p3: F32x4) -> f32 {
	e1 := p1 - p0
	e2 := p2 - p0
	e3 := p3 - p0
	c1 := cross3(e1, e2)
	c2 := cross3(e2, e3)
	return dot3(c1, c1) + dot3(c2, c2)
}

add_contact_point :: proc "contextless" (
	m: ^PersistentManifold,
	new_pt: ManifoldPoint,
) -> (warm_hit: bool, replaced: bool) {
	// 1. Check for existing persistent contact by feature ID or spatial proximity
	for i := i32(0); i < m.point_count; i += 1 {
		existing := &m.pts[i]
		d := existing.local_a - new_pt.local_a
		if existing.feature_id == new_pt.feature_id || dot3(d, d) < MATCH_THRESHOLD_SQ {
			// Preserve accumulated solver impulses for warm-starting!
			jn := existing.normal_impulse * 0.88
			jt1 := existing.tangent1_impulse * 0.85
			jt2 := existing.tangent2_impulse * 0.85
			life := existing.life_frames
			existing^ = new_pt
			existing.normal_impulse = jn
			existing.tangent1_impulse = jt1
			existing.tangent2_impulse = jt2
			existing.life_frames = life + 1
			return true, false
		}
	}

	// 2. Append if < 4 points
	if m.point_count < 4 {
		m.pts[m.point_count] = new_pt
		m.point_count += 1
		return false, false
	}

	// 3. Keep deepest point and maximize 4-point quad support area
	deepest_idx := i32(0)
	max_depth := m.pts[0].depth
	for i := i32(1); i < 4; i += 1 {
		if m.pts[i].depth > max_depth {
			max_depth = m.pts[i].depth
			deepest_idx = i
		}
	}

	best_slot := i32(0)
	best_area: f32 = -1.0

	for cand := i32(0); cand < 4; cand += 1 {
		if cand == deepest_idx && new_pt.depth <= max_depth {
			continue
		}
		p0 := cand == 0 ? new_pt.local_a : m.pts[0].local_a
		p1 := cand == 1 ? new_pt.local_a : m.pts[1].local_a
		p2 := cand == 2 ? new_pt.local_a : m.pts[2].local_a
		p3 := cand == 3 ? new_pt.local_a : m.pts[3].local_a
		sc := area_score_4(p0, p1, p2, p3)
		if sc > best_area {
			best_area = sc
			best_slot = cand
		}
	}

	m.pts[best_slot] = new_pt
	return false, true
}
