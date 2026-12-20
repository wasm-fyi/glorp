package main

import "core:math"
import "core:simd"

N_TRAIN :: 128
N_VAL   :: 32
N_TOTAL :: N_TRAIN + N_VAL
P_FEATS :: 64

F32x4 :: #simd[4]f32
I32x4 :: #simd[4]i32

Dataset :: struct {
	x_train:   [P_FEATS][N_TRAIN]f32,
	y_train:   [N_TRAIN]f32,
	x_val:     [P_FEATS][N_VAL]f32,
	y_val:     [N_VAL]f32,
	col_mean:  [P_FEATS]f32,
	col_scale: [P_FEATS]f32,
	y_mean:    f32,
	beta_true: [P_FEATS]f32,
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// Irwin-Hall approximate N(0, 1) variate from 12 uniform [0, 1) draws.
rand_normal :: proc "contextless" (rng: ^u64) -> f32 {
	sum: f32 = 0.0
	for _ in 0 ..< 12 {
		u := f32(splitmix64(rng) >> 40) * (1.0 / 16777216.0)
		sum += u
	}
	return sum - 6.0
}

simd_dot_n :: proc "contextless" (a: []f32, b: []f32, n: int) -> f32 {
	acc := F32x4{0, 0, 0, 0}
	i := 0
	for ; i + 4 <= n; i += 4 {
		va := F32x4{a[i], a[i + 1], a[i + 2], a[i + 3]}
		vb := F32x4{b[i], b[i + 1], b[i + 2], b[i + 3]}
		acc += va * vb
	}
	arr := simd.to_array(acc)
	total := arr[0] + arr[1] + arr[2] + arr[3]
	for ; i < n; i += 1 {
		total += a[i] * b[i]
	}
	return total
}

simd_axpy_n :: proc "contextless" (y: []f32, a: f32, x: []f32, n: int) {
	va := F32x4{a, a, a, a}
	i := 0
	for ; i + 4 <= n; i += 4 {
		vy := F32x4{y[i], y[i + 1], y[i + 2], y[i + 3]}
		vx := F32x4{x[i], x[i + 1], x[i + 2], x[i + 3]}
		res := vy + va * vx
		arr := simd.to_array(res)
		y[i + 0] = arr[0]
		y[i + 1] = arr[1]
		y[i + 2] = arr[2]
		y[i + 3] = arr[3]
	}
	for ; i < n; i += 1 {
		y[i] += a * x[i]
	}
}

build_synthetic_dataset :: proc "contextless" (ds: ^Dataset, seed: u64) {
	rng := seed

	for j := 0; j < P_FEATS; j += 1 {
		ds.beta_true[j] = 0.0
	}
	// Plant 8 sparse active predictors across correlated blocks
	ds.beta_true[2]  =  2.40
	ds.beta_true[7]  = -1.85
	ds.beta_true[14] =  1.50
	ds.beta_true[21] = -1.25
	ds.beta_true[29] =  0.95
	ds.beta_true[38] = -0.78
	ds.beta_true[47] =  0.62
	ds.beta_true[59] = -0.45

	// Block AR(1) correlation factor rho = 0.68 within 8-feature groups
	rho :: f32(0.68)
	innov_scale := math.sqrt(f32(1.0) - rho * rho)

	for i := 0; i < N_TOTAL; i += 1 {
		row: [P_FEATS]f32
		for blk := 0; blk < P_FEATS; blk += 8 {
			z := rand_normal(&rng)
			row[blk] = z
			for k := 1; k < 8; k += 1 {
				z = rho * z + innov_scale * rand_normal(&rng)
				row[blk + k] = z
			}
		}

		// Slight deterministic feature drift & scale heterogeneity
		signal: f32 = 0.0
		for j := 0; j < P_FEATS; j += 1 {
			scale := f32(1.0) + f32(j & 7) * 0.12
			val := row[j] * scale + f32(j % 5) * 0.05
			row[j] = val
			signal += val * ds.beta_true[j]
		}
		noise := 0.35 * rand_normal(&rng)
		y_val := signal + noise

		if i < N_TRAIN {
			for j := 0; j < P_FEATS; j += 1 {
				ds.x_train[j][i] = row[j]
			}
			ds.y_train[i] = y_val
		} else {
			vi := i - N_TRAIN
			for j := 0; j < P_FEATS; j += 1 {
				ds.x_val[j][vi] = row[j]
			}
			ds.y_val[vi] = y_val
		}
	}

	// Center y_train
	y_sum: f32 = 0.0
	for i := 0; i < N_TRAIN; i += 1 {
		y_sum += ds.y_train[i]
	}
	ds.y_mean = y_sum / f32(N_TRAIN)
	for i := 0; i < N_TRAIN; i += 1 {
		ds.y_train[i] -= ds.y_mean
	}
	for i := 0; i < N_VAL; i += 1 {
		ds.y_val[i] -= ds.y_mean
	}

	// Standardize each feature column so sum_i x_{j,i}^2 == N_TRAIN
	inv_n := f32(1.0) / f32(N_TRAIN)
	for j := 0; j < P_FEATS; j += 1 {
		acc := F32x4{0, 0, 0, 0}
		for i := 0; i < N_TRAIN; i += 4 {
			v := F32x4{ds.x_train[j][i], ds.x_train[j][i + 1], ds.x_train[j][i + 2], ds.x_train[j][i + 3]}
			acc += v
		}
		arr := simd.to_array(acc)
		mu := (arr[0] + arr[1] + arr[2] + arr[3]) * inv_n
		ds.col_mean[j] = mu

		vmu := F32x4{mu, mu, mu, mu}
		var_acc := F32x4{0, 0, 0, 0}
		for i := 0; i < N_TRAIN; i += 4 {
			v := F32x4{ds.x_train[j][i], ds.x_train[j][i + 1], ds.x_train[j][i + 2], ds.x_train[j][i + 3]}
			d := v - vmu
			da := simd.to_array(d)
			ds.x_train[j][i + 0] = da[0]
			ds.x_train[j][i + 1] = da[1]
			ds.x_train[j][i + 2] = da[2]
			ds.x_train[j][i + 3] = da[3]
			var_acc += d * d
		}
		va := simd.to_array(var_acc)
		sd := math.sqrt((va[0] + va[1] + va[2] + va[3]) * inv_n)
		if sd < 1e-6 {
			sd = 1.0
		}
		ds.col_scale[j] = sd
		inv_sd := f32(1.0) / sd
		vsd := F32x4{inv_sd, inv_sd, inv_sd, inv_sd}
		for i := 0; i < N_TRAIN; i += 4 {
			v := F32x4{ds.x_train[j][i], ds.x_train[j][i + 1], ds.x_train[j][i + 2], ds.x_train[j][i + 3]}
			sa := simd.to_array(v * vsd)
			ds.x_train[j][i + 0] = sa[0]
			ds.x_train[j][i + 1] = sa[1]
			ds.x_train[j][i + 2] = sa[2]
			ds.x_train[j][i + 3] = sa[3]
		}
		for i := 0; i < N_VAL; i += 1 {
			ds.x_val[j][i] = (ds.x_val[j][i] - mu) * inv_sd
		}
	}
}
