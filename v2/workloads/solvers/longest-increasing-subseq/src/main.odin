package main

import "core:simd"

g_ws: LisWorkspace
g_seq: [MAX_N]i32
g_heights: [MAX_N]i32
g_env: [MAX_N]Envelope
g_oracle_dp: [256]i32

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for i := 0; i < 8; i += 1 {
		x ~= (w & 0xFF)
		x *= 1099511628211
		w >>= 8
	}
	return x
}

synth_seq :: proc "contextless" (seed_in: u64, out: []i32, mode: int) {
	s := seed_in
	n := len(out)
	for i := 0; i < n; i += 1 {
		s = s * 6364136223846793005 + 1442695040888963407
		raw := i32((s >> 33) & 0x7FFF_FFFF)
		if mode == 0 {
			// Quasi-random with mild upward drift
			out[i] = (raw % 50000) + i32(i * 3)
		} else if mode == 1 {
			// Sawtooth + noise (tests patience pile splitting)
			out[i] = i32((i * 197) % 1024) + (raw % 64) - 32
		} else {
			// Bitonic / multi-modal wave
			half := n / 2
			slope := i if i < half else (n - i)
			out[i] = i32(slope * 17) + (raw % 400) - 200
		}
	}
}

synth_envelopes :: proc "contextless" (seed_in: u64, env: []Envelope) {
	s := seed_in
	for i := 0; i < len(env); i += 1 {
		s = s * 6364136223846793005 + 1442695040888963407
		w := i32(((s >> 32) % 2000) + 1)
		s = s * 6364136223846793005 + 1442695040888963407
		h := i32(((s >> 32) % 2000) + 1)
		env[i] = Envelope{w = w, h = h}
	}
}

simd_hash_i32 :: proc "contextless" (arr: []i32, h: u64) -> u64 {
	acc := U32x4{2166136261, 2166136261, 2166136261, 2166136261}
	prime := U32x4{16777619, 16777619, 16777619, 16777619}
	i := 0
	for ; i + 4 <= len(arr); i += 4 {
		v := U32x4{u32(arr[i]), u32(arr[i + 1]), u32(arr[i + 2]), u32(arr[i + 3])}
		acc = (acc ~ v) * prime
	}
	parts := simd.to_array(acc)
	res := h
	for lane := 0; lane < 4; lane += 1 {
		res = fnv1a64(res, u64(parts[lane]))
	}
	for ; i < len(arr); i += 1 {
		res = fnv1a64(res, u64(u32(arr[i])))
	}
	return res
}

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 14695981039346656037

	// 1. Small O(n^2) oracle cross-check on 1D LIS
	for trial := 0; trial < 4; trial += 1 {
		n := 160 + trial * 24
		synth_seq(u64(0x1357_2468 + trial * 17), g_seq[:n], trial % 3)
		lis_len := lis_strict_nlogn(&g_ws, g_seq[:n])
		oracle := lis_oracle_n2(g_seq[:n], g_oracle_dp[:n])
		if lis_len != oracle {
			return 0xDEAD0001
		}
		// Verify reconstructed chain strictly increases in both index and value
		for k := 1; k < lis_len; k += 1 {
			i0 := g_ws.out_idx[k - 1]
			i1 := g_ws.out_idx[k]
			if i0 >= i1 || g_seq[i0] >= g_seq[i1] {
				return 0xDEAD0002
			}
		}
		checksum = fnv1a64(checksum, u64(lis_len))
		checksum = simd_hash_i32(g_ws.out_idx[:lis_len], checksum)
	}

	// 2. Large O(n log n) 1D LIS + Longest Bitonic Subsequence (N = 4096)
	for mode := 0; mode < 3; mode += 1 {
		synth_seq(u64(0xCAFE_BABE) + u64(mode * 101), g_seq[:MAX_N], mode)
		lis_len := lis_strict_nlogn(&g_ws, g_seq[:MAX_N])
		for k := 1; k < lis_len; k += 1 {
			i0 := g_ws.out_idx[k - 1]
			i1 := g_ws.out_idx[k]
			if i0 >= i1 || g_seq[i0] >= g_seq[i1] {
				return 0xDEAD0003
			}
		}
		bitonic_len := longest_bitonic_nlogn(&g_ws, g_seq[:MAX_N])
		if bitonic_len < lis_len {
			return 0xDEAD0004
		}
		checksum = fnv1a64(checksum, u64(lis_len))
		checksum = fnv1a64(checksum, u64(bitonic_len))
		checksum = simd_hash_i32(g_ws.out_idx[:lis_len], checksum)
	}

	// 3. 2D Russian-Doll Envelopes (N = 2048 & 4096)
	sizes := [2]int{2048, 4096}
	for s_idx := 0; s_idx < 2; s_idx += 1 {
		n := sizes[s_idx]
		synth_envelopes(u64(0x9E37_79B9) + u64(s_idx * 4099), g_env[:n])
		chain_len := russian_doll_2d(&g_ws, g_env[:n], g_heights[:n])
		for k := 1; k < chain_len; k += 1 {
			e0 := g_env[g_ws.out_idx[k - 1]]
			e1 := g_env[g_ws.out_idx[k]]
			if e0.w >= e1.w || e0.h >= e1.h {
				return 0xDEAD0005
			}
		}
		checksum = fnv1a64(checksum, u64(chain_len))
		checksum = simd_hash_i32(g_ws.out_idx[:chain_len], checksum)
	}

	return checksum
}
