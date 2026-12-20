package main

TABLE_CAP :: 512
TABLE_MASK :: TABLE_CAP - 1
MAX_STALE_FRAMES :: 3

CacheStats :: struct {
	warm_hits: u32,
	new_points: u32,
	drift_pruned: u32,
	area_replaced: u32,
	evicted: u32,
}

ManifoldCache :: struct {
	slots: [TABLE_CAP]PersistentManifold,
	active_count: u32,
}

make_pair_key :: #force_inline proc "contextless" (a, b: u32) -> u64 {
	lo := a < b ? a : b
	hi := a < b ? b : a
	return (u64(lo) << 32) | u64(hi)
}

hash_pair_key :: #force_inline proc "contextless" (k: u64) -> u32 {
	h := k * 11400714819323198485
	return u32((h >> 55) & TABLE_MASK)
}

cache_reset :: proc "contextless" (c: ^ManifoldCache) {
	for i := 0; i < TABLE_CAP; i += 1 {
		c.slots[i].state = 0
		c.slots[i].key = 0
		c.slots[i].point_count = 0
	}
	c.active_count = 0
}

cache_get_or_insert :: proc "contextless" (
	c: ^ManifoldCache,
	body_a, body_b: u32,
	normal: F32x4,
	frame: u32,
) -> ^PersistentManifold {
	key := make_pair_key(body_a, body_b)
	idx := hash_pair_key(key)
	first_tombstone: i32 = -1

	for probe := 0; probe < TABLE_CAP; probe += 1 {
		slot := &c.slots[idx]
		if slot.state == 0 {
			target := first_tombstone >= 0 ? &c.slots[first_tombstone] : slot
			target.key = key
			target.normal = normal
			target.point_count = 0
			target.last_frame = frame
			target.state = 1
			c.active_count += 1
			return target
		}
		if slot.state == 1 && slot.key == key {
			slot.normal = normal
			slot.last_frame = frame
			return slot
		}
		if slot.state == 2 && first_tombstone < 0 {
			first_tombstone = i32(idx)
		}
		idx = (idx + 1) & TABLE_MASK
	}
	return nil
}

cache_refresh_and_evict :: proc "contextless" (
	c: ^ManifoldCache,
	poses: []BodyPose,
	frame: u32,
	stats: ^CacheStats,
) {
	for i := 0; i < TABLE_CAP; i += 1 {
		slot := &c.slots[i]
		if slot.state != 1 do continue

		if frame > slot.last_frame + MAX_STALE_FRAMES {
			slot.state = 2 // tombstone
			slot.point_count = 0
			c.active_count -= 1
			stats.evicted += 1
			continue
		}

		ba := u32(slot.key >> 32)
		bb := u32(slot.key & 0xFFFFFFFF)
		stats.drift_pruned += refresh_and_prune_manifold(slot, &poses[ba], &poses[bb])
		if slot.point_count == 0 && frame > slot.last_frame {
			slot.state = 2
			c.active_count -= 1
			stats.evicted += 1
		}
	}
}
