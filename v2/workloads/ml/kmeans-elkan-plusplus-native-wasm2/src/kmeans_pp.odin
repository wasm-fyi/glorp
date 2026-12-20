package main

// D^2 K-Means++ seeding (Arthur & Vassilvitskii 2007).
// Selects `k` initial centroids from `n` points in `dims` dimensions.
kmeans_plusplus_seed :: proc "contextless" (
	points: [^]f64,
	n: int,
	dims: int,
	k: int,
	centroids: [^]f64,
	min_d2: [^]f64,
	rng: ^u64,
) {
	// 1. Choose first center uniformly at random
	first_idx := int(splitmix64(rng) % u64(n))
	for d := 0; d < dims; d += 1 {
		centroids[d] = points[first_idx * dims + d]
	}

	total_d2 := 0.0
	for i := 0; i < n; i += 1 {
		d2 := sq_dist(&points[i * dims], centroids, dims)
		min_d2[i] = d2
		total_d2 += d2
	}

	// 2. Choose remaining k-1 centers with probability proportional to D(x)^2
	for c := 1; c < k; c += 1 {
		target := rand_unit_f64(rng) * total_d2
		chosen := n - 1
		acc := 0.0
		for i := 0; i < n; i += 1 {
			acc += min_d2[i]
			if acc >= target {
				chosen = i
				break
			}
		}

		c_ptr := ([^]f64)(&centroids[c * dims])
		p_ptr := ([^]f64)(&points[chosen * dims])
		for d := 0; d < dims; d += 1 {
			c_ptr[d] = p_ptr[d]
		}

		// Update min_d2[i] = min(min_d2[i], ||x_i - c_new||^2)
		total_d2 = 0.0
		for i := 0; i < n; i += 1 {
			d2 := sq_dist(&points[i * dims], c_ptr, dims)
			if d2 < min_d2[i] {
				min_d2[i] = d2
			}
			total_d2 += min_d2[i]
		}
	}
}
