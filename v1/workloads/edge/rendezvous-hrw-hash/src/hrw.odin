package main

MAX_POPS :: 48

PopNode :: struct {
	pop_id:      u32,
	node_salt:   u64,
	weight:      u32,
	region_mask: u16,
	healthy:     bool,
}

PopCluster :: struct {
	pops:  [MAX_POPS]PopNode,
	count: int,
}

mix64 :: proc "contextless" (x: u64) -> u64 {
	z := x
	z ~= z >> 30
	z *= 0xbf58476d1ce4e5b9
	z ~= z >> 27
	z *= 0x94d049bb133111eb
	z ~= z >> 31
	return z
}

clz64 :: proc "contextless" (v: u64) -> u32 {
	if v == 0 {
		return 64
	}
	n: u32 = 0
	x := v
	if (x >> 32) == 0 { n += 32; x <<= 32 }
	if (x >> 48) == 0 { n += 16; x <<= 16 }
	if (x >> 56) == 0 { n += 8;  x <<= 8  }
	if (x >> 60) == 0 { n += 4;  x <<= 4  }
	if (x >> 62) == 0 { n += 2;  x <<= 2  }
	if (x >> 63) == 0 { n += 1 }
	return n
}

// Computes fixed-point Q16.16 approximation of -log2(u / 2^64) for u in [1, 2^64-1].
// Using exponential-race equivalence, minimizing (-log2(U) / weight) yields exact
// weighted selection probabilities P(i) = weight_i / sum(weights).
neg_log2_q16 :: proc "contextless" (u_in: u64) -> u64 {
	u := u_in
	if u == 0 {
		u = 1
	}
	k := clz64(u)
	norm := u << k // top bit (bit 63) is 1
	// Fractional x in [0, 1) represented in Q16: [0..65535]
	x := (norm >> 47) & 0xFFFF
	// log2(1 + x) in Q16 ~= x * (94548 - 29012 * x / 65536) / 65536
	// At x=0 => 0; at x=65535 => ~65536
	log2_1px := (x * (94548 - ((29012 * x) >> 16))) >> 16
	if log2_1px > 65535 {
		log2_1px = 65535
	}
	frac := 65536 - log2_1px
	return (u64(k) << 16) + frac
}

hrw_score :: proc "contextless" (key_hash: u64, node_salt: u64, weight: u32) -> u64 {
	h := mix64(key_hash ~ (node_salt * 0x9e3779b97f4a7c15))
	nl2 := neg_log2_q16(h)
	// Scale up before dividing by weight to preserve sub-integer ordering; smaller score wins.
	w := u64(weight)
	if w == 0 {
		return 0xFFFFFFFFFFFFFFFF
	}
	return (nl2 << 20) / w
}

cluster_add_pop :: proc "contextless" (c: ^PopCluster, pop_id: u32, salt: u64, weight: u32, region_mask: u16) -> bool {
	if c.count >= MAX_POPS || weight == 0 {
		return false
	}
	c.pops[c.count] = PopNode{
		pop_id      = pop_id,
		node_salt   = mix64(salt ~ u64(pop_id)),
		weight      = weight,
		region_mask = region_mask,
		healthy     = true,
	}
	c.count += 1
	return true
}

cluster_set_health :: proc "contextless" (c: ^PopCluster, pop_id: u32, healthy: bool) {
	for i := 0; i < c.count; i += 1 {
		if c.pops[i].pop_id == pop_id {
			c.pops[i].healthy = healthy
			return
		}
	}
}

select_primary :: proc "contextless" (c: ^PopCluster, key_hash: u64, req_region: u16) -> i32 {
	best_id: i32 = -1
	best_score: u64 = 0xFFFFFFFFFFFFFFFF

	for i := 0; i < c.count; i += 1 {
		p := c.pops[i]
		if !p.healthy {
			continue
		}
		if req_region != 0 && (p.region_mask & req_region) == 0 {
			continue
		}
		sc := hrw_score(key_hash, p.node_salt, p.weight)
		if sc < best_score || (sc == best_score && i32(p.pop_id) < best_id) {
			best_score = sc
			best_id = i32(p.pop_id)
		}
	}
	return best_id
}

select_top_k :: proc "contextless" (c: ^PopCluster, key_hash: u64, req_region: u16, out_ids: []i32) -> int {
	k := len(out_ids)
	if k == 0 {
		return 0
	}
	best_scores: [8]u64
	if k > 8 {
		k = 8
	}
	filled := 0
	for i := 0; i < k; i += 1 {
		out_ids[i] = -1
		best_scores[i] = 0xFFFFFFFFFFFFFFFF
	}

	for i := 0; i < c.count; i += 1 {
		p := c.pops[i]
		if !p.healthy {
			continue
		}
		if req_region != 0 && (p.region_mask & req_region) == 0 {
			continue
		}
		sc := hrw_score(key_hash, p.node_salt, p.weight)
		pid := i32(p.pop_id)

		pos := filled
		for pos > 0 {
			prev_sc := best_scores[pos - 1]
			if sc < prev_sc || (sc == prev_sc && pid < out_ids[pos - 1]) {
				if pos < k {
					best_scores[pos] = prev_sc
					out_ids[pos] = out_ids[pos - 1]
				}
				pos -= 1
			} else {
				break
			}
		}
		if pos < k {
			best_scores[pos] = sc
			out_ids[pos] = pid
			if filled < k {
				filled += 1
			}
		}
	}
	return filled
}
