package main

Rng :: struct {
	state: u64,
}

rng_next_u32 :: proc "contextless" (r: ^Rng) -> u32 {
	r.state = r.state * 6364136223846793005 + 1442695040888963407
	return u32(r.state >> 32)
}

rng_unit :: proc "contextless" (r: ^Rng) -> f32 {
	return f32(rng_next_u32(r) & 0xFFFFFF) / 16777216.0
}

rng_signed :: proc "contextless" (r: ^Rng) -> f32 {
	return rng_unit(r) * 2.0 - 1.0
}

// Generates a structured 3D urban LiDAR environment (ground, two orthogonal building walls,
// diagonal ramp, and cylindrical pillars) with deterministic measurement noise.
generate_lidar_scene :: proc "contextless" (
	pts: []Vec3,
	seed: u64,
	pose_tf: SE3,
	noise_std: f32,
) -> i32 {
	rng := Rng{state = seed}
	idx: i32 = 0

	// 1. Road ground plane (260 points)
	for _ in 0 ..< 260 {
		x := rng_signed(&rng) * 9.0
		y := rng_signed(&rng) * 7.0
		z := 0.02 * x - 0.015 * y + rng_signed(&rng) * noise_std
		pts[idx] = mat3_vec(pose_tf.R, Vec3{x, y, z}) + pose_tf.t
		idx += 1
	}

	// 2. Building facade A at y = +5.5 (180 points)
	for _ in 0 ..< 180 {
		x := rng_signed(&rng) * 8.5
		z := rng_unit(&rng) * 4.2
		y := 5.5 + rng_signed(&rng) * noise_std
		pts[idx] = mat3_vec(pose_tf.R, Vec3{x, y, z}) + pose_tf.t
		idx += 1
	}

	// 3. Building facade B at x = +7.2 (160 points)
	for _ in 0 ..< 160 {
		y := rng_signed(&rng) * 5.2
		z := rng_unit(&rng) * 3.8
		x := 7.2 + rng_signed(&rng) * noise_std
		pts[idx] = mat3_vec(pose_tf.R, Vec3{x, y, z}) + pose_tf.t
		idx += 1
	}

	// 4. Slanted retaining wall / curb ramp (120 points)
	for _ in 0 ..< 120 {
		x := -4.0 + rng_unit(&rng) * 6.0
		y := -4.2 + rng_unit(&rng) * 2.5
		z := 0.45 * (y + 4.2) + 0.1 + rng_signed(&rng) * noise_std
		pts[idx] = mat3_vec(pose_tf.R, Vec3{x, y, z}) + pose_tf.t
		idx += 1
	}

	// 5. Two cylindrical pillars (80 points)
	centers := [2][2]f32{{-3.2, 2.0}, {2.5, -1.8}}
	for c in 0 ..< 2 {
		for _ in 0 ..< 40 {
			ang := rng_unit(&rng) * TWO_PI
			z := rng_unit(&rng) * 3.0
			rad := 0.55 + rng_signed(&rng) * noise_std
			x := centers[c][0] + rad * cos_f32(ang)
			y := centers[c][1] + rad * sin_f32(ang)
			pts[idx] = mat3_vec(pose_tf.R, Vec3{x, y, z}) + pose_tf.t
			idx += 1
		}
	}

	return idx
}
