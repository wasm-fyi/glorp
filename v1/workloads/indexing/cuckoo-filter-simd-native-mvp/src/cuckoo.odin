package main

import "core:simd"

BUCKET_BITS  :: 12
NUM_BUCKETS  :: 1 << BUCKET_BITS // 4096 buckets
BUCKET_MASK  :: NUM_BUCKETS - 1
SLOTS        :: 4                // 4 x 12-bit fingerprints per bucket (stored as u16)
MAX_KICKS    :: 512
STASH_CAP    :: 8

Bucket :: struct #align(8) {
	tags: [SLOTS]u16,
}

Victim :: struct {
	bucket: u32,
	fp:     u16,
	active: bool,
}

CuckooFilter :: struct {
	buckets:     [NUM_BUCKETS]Bucket,
	stash:       [STASH_CAP]Victim,
	stash_count: u32,
	count:       u32,
	total_kicks: u64,
	rng:         u64,
}

g_filter: CuckooFilter

cuckoo_reset :: proc "contextless" (seed: u64) {
	for i in 0 ..< NUM_BUCKETS {
		g_filter.buckets[i].tags = {0, 0, 0, 0}
	}
	for i in 0 ..< STASH_CAP {
		g_filter.stash[i] = Victim{}
	}
	g_filter.stash_count = 0
	g_filter.count = 0
	g_filter.total_kicks = 0
	g_filter.rng = seed | 1
}

mix64 :: #force_inline proc "contextless" (x: u64) -> u64 {
	z := x
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

// 12-bit non-zero fingerprint + primary bucket index
key_index_and_fp :: #force_inline proc "contextless" (key: u64) -> (idx: u32, fp: u16) {
	h := mix64(key ~ 0x9e3779b97f4a7c15)
	idx = u32(h) & BUCKET_MASK
	raw := u16((h >> 32) & 0x0FFF)
	if raw == 0 {
		raw = 1
	}
	fp = raw
	return idx, fp
}

// Partial-key XOR alternate bucket: involution alt_index(alt_index(i, fp), fp) == i
alt_index :: #force_inline proc "contextless" (idx: u32, fp: u16) -> u32 {
	// Murmur3 32-bit mix on the 12-bit fingerprint
	h := u32(fp) * 0x5bd1e995
	h ~= h >> 15
	h *= 0x27d4eb2d
	return (idx ~ h) & BUCKET_MASK
}

// Load two 4-slot buckets (8 x u16) into a single 128-bit SIMD register
load_pair_simd :: #force_inline proc "contextless" (b1: u32, b2: u32) -> simd.u16x8 {
	t1 := g_filter.buckets[b1].tags
	t2 := g_filter.buckets[b2].tags
	return simd.u16x8{t1[0], t1[1], t1[2], t1[3], t2[0], t2[1], t2[2], t2[3]}
}

// Load single 4-slot bucket into lower 4 lanes, with 0xFFFF in upper 4 lanes
load_one_simd :: #force_inline proc "contextless" (b: u32) -> simd.u16x8 {
	t := g_filter.buckets[b].tags
	return simd.u16x8{t[0], t[1], t[2], t[3], 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF}
}

// Returns 8-bit mask: bit i set iff lane i == target (0..7)
simd_match_mask8 :: #force_inline proc "contextless" (vec: simd.u16x8, target: u16) -> u32 {
	cmp := simd.lanes_eq(vec, simd.u16x8(target))
	bs := simd.extract_msbs(cmp)
	return u32(transmute(u8)bs)
}

cuckoo_contains :: proc "contextless" (key: u64) -> bool {
	i1, fp := key_index_and_fp(key)
	i2 := alt_index(i1, fp)

	pair := load_pair_simd(i1, i2)
	if simd_match_mask8(pair, fp) != 0 {
		return true
	}

	if g_filter.stash_count > 0 {
		for s in 0 ..< STASH_CAP {
			v := g_filter.stash[s]
			if v.active && v.fp == fp && (v.bucket == i1 || v.bucket == i2) {
				return true
			}
		}
	}
	return false
}

insert_into_bucket_simd :: #force_inline proc "contextless" (b: u32, fp: u16) -> bool {
	v := load_one_simd(b)
	mask := simd_match_mask8(v, 0)
	if mask == 0 {
		return false
	}
	// First matching lane index: tzcnt / 2
	slot := intrinsics_ctz_u32(mask)
	g_filter.buckets[b].tags[slot] = fp
	return true
}

intrinsics_ctz_u32 :: #force_inline proc "contextless" (x: u32) -> u32 {
	// Wasm i32.ctz
	if x == 0 do return 32
	n: u32 = 0
	v := x
	if (v & 0xFFFF) == 0 { n += 16; v >>= 16 }
	if (v & 0x00FF) == 0 { n += 8;  v >>= 8  }
	if (v & 0x000F) == 0 { n += 4;  v >>= 4  }
	if (v & 0x0003) == 0 { n += 2;  v >>= 2  }
	if (v & 0x0001) == 0 { n += 1 }
	return n
}

cuckoo_insert :: proc "contextless" (key: u64) -> bool {
	i1, fp := key_index_and_fp(key)
	i2 := alt_index(i1, fp)

	// Fast path: check both buckets in parallel using SIMD128 for an empty slot (0)
	pair := load_pair_simd(i1, i2)
	empty_mask := simd_match_mask8(pair, 0)
	if empty_mask != 0 {
		lane := intrinsics_ctz_u32(empty_mask)
		if lane < SLOTS {
			g_filter.buckets[i1].tags[lane] = fp
		} else {
			g_filter.buckets[i2].tags[lane - SLOTS] = fp
		}
		g_filter.count += 1
		return true
	}

	// Eviction relocation chain using partial-key XOR
	g_filter.rng = mix64(g_filter.rng)
	cur_idx := (g_filter.rng & 1) == 0 ? i1 : i2
	cur_fp := fp

	for kick in 0 ..< MAX_KICKS {
		g_filter.total_kicks += 1
		g_filter.rng ~= g_filter.rng << 13
		g_filter.rng ~= g_filter.rng >> 7
		g_filter.rng ~= g_filter.rng << 17
		slot := u32(g_filter.rng) & (SLOTS - 1)

		evicted := g_filter.buckets[cur_idx].tags[slot]
		g_filter.buckets[cur_idx].tags[slot] = cur_fp
		cur_fp = evicted
		cur_idx = alt_index(cur_idx, cur_fp)

		if insert_into_bucket_simd(cur_idx, cur_fp) {
			g_filter.count += 1
			return true
		}
		_ = kick
	}

	// Place evicted fingerprint in bounded victim stash if space available
	for s in 0 ..< STASH_CAP {
		if !g_filter.stash[s].active {
			g_filter.stash[s] = Victim{bucket = cur_idx, fp = cur_fp, active = true}
			g_filter.stash_count += 1
			g_filter.count += 1
			return true
		}
	}
	return false
}

cuckoo_delete :: proc "contextless" (key: u64) -> bool {
	i1, fp := key_index_and_fp(key)
	i2 := alt_index(i1, fp)

	pair := load_pair_simd(i1, i2)
	match_mask := simd_match_mask8(pair, fp)
	if match_mask != 0 {
		lane := intrinsics_ctz_u32(match_mask)
		if lane < SLOTS {
			g_filter.buckets[i1].tags[lane] = 0
		} else {
			g_filter.buckets[i2].tags[lane - SLOTS] = 0
		}
		g_filter.count -= 1

		// Attempt to promote a stashed victim back into buckets if possible
		if g_filter.stash_count > 0 {
			for s in 0 ..< STASH_CAP {
				v := g_filter.stash[s]
				if v.active {
					vb2 := alt_index(v.bucket, v.fp)
					if insert_into_bucket_simd(v.bucket, v.fp) || insert_into_bucket_simd(vb2, v.fp) {
						g_filter.stash[s].active = false
						g_filter.stash_count -= 1
						break
					}
				}
			}
		}
		return true
	}

	if g_filter.stash_count > 0 {
		for s in 0 ..< STASH_CAP {
			v := g_filter.stash[s]
			if v.active && v.fp == fp && (v.bucket == i1 || v.bucket == i2) {
				g_filter.stash[s].active = false
				g_filter.stash_count -= 1
				g_filter.count -= 1
				return true
			}
		}
	}
	return false
}

// SIMD128 bucket occupancy summary across all 4096 buckets
cuckoo_checksum_buckets_simd :: proc "contextless" () -> u64 {
	h: u64 = 14695981039346656037
	zeros := simd.u16x8(0)
	for i := 0; i < NUM_BUCKETS; i += 2 {
		pair := load_pair_simd(u32(i), u32(i + 1))
		occ := simd.lanes_ne(pair, zeros)
		sum_vec := simd.sub(simd.u16x8(0), occ) // 1 where occupied, 0 where empty
		lanes := transmute([8]u16)sum_vec
		pop := u64(lanes[0] + lanes[1] + lanes[2] + lanes[3] + lanes[4] + lanes[5] + lanes[6] + lanes[7])
		raw := transmute([2]u64)pair
		h = (h ~ (raw[0] + pop)) * 1099511628211
		h = (h ~ raw[1]) * 1099511628211
	}
	return h
}
