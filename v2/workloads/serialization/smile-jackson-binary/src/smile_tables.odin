package main

import "base:intrinsics"

SMILE_MAX_SHARED_STRINGS :: 1024
SMILE_SHORT_SHARED_KEYS  :: 64
SMILE_SHORT_SHARED_VALS  :: 31
SMILE_MAX_STR_LEN        :: 64
SMILE_HASH_CAP           :: 2048 // power of 2 >= 2 * 1024

StringRingTable :: struct {
	entries: [SMILE_MAX_SHARED_STRINGS][SMILE_MAX_STR_LEN]u8,
	lengths: [SMILE_MAX_SHARED_STRINGS]u8,
	hashes:  [SMILE_MAX_SHARED_STRINGS]u32,
	buckets: [SMILE_HASH_CAP]i16, // -1 = empty, >=0 = slot index
	count:   u16,
	hits:    u32,
	misses:  u32,
	resets:  u32,
}

table_reset :: proc "contextless" (t: ^StringRingTable) {
	intrinsics.mem_zero(&t.lengths[0], size_of(t.lengths))
	for i := 0; i < SMILE_HASH_CAP; i += 1 {
		t.buckets[i] = -1
	}
	t.count = 0
}

table_clear_all :: proc "contextless" (t: ^StringRingTable) {
	t.hits = 0
	t.misses = 0
	t.resets = 0
	table_reset(t)
}

hash_str32 :: #force_inline proc "contextless" (s: []u8) -> u32 {
	h := u32(2166136261)
	for b in s {
		h ~= u32(b)
		h *= 16777619
	}
	return h
}

bytes_eq :: #force_inline proc "contextless" (a, b: []u8) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i += 1 {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

table_find :: proc "contextless" (t: ^StringRingTable, s: []u8) -> (u16, bool) {
	if len(s) == 0 || len(s) > SMILE_MAX_STR_LEN {
		return 0, false
	}
	h := hash_str32(s)
	idx := h & (SMILE_HASH_CAP - 1)
	for step := 0; step < SMILE_HASH_CAP; step += 1 {
		slot := t.buckets[idx]
		if slot < 0 {
			return 0, false
		}
		si := u16(slot)
		if t.hashes[si] == h && int(t.lengths[si]) == len(s) {
			if bytes_eq(t.entries[si][:len(s)], s) {
				t.hits += 1
				return si, true
			}
		}
		idx = (idx + 1) & (SMILE_HASH_CAP - 1)
	}
	return 0, false
}

table_add :: proc "contextless" (t: ^StringRingTable, s: []u8) -> u16 {
	if len(s) == 0 || len(s) > SMILE_MAX_STR_LEN {
		return 0xFFFF
	}
	// Per Smile spec, when 1024-entry table fills, clear and wrap to index 0
	if t.count >= SMILE_MAX_SHARED_STRINGS {
		table_reset(t)
		t.resets += 1
	}
	slot := t.count
	t.count += 1
	t.misses += 1

	h := hash_str32(s)
	t.hashes[slot] = h
	t.lengths[slot] = u8(len(s))
	intrinsics.mem_copy_non_overlapping(&t.entries[slot][0], &s[0], len(s))

	idx := h & (SMILE_HASH_CAP - 1)
	for step := 0; step < SMILE_HASH_CAP; step += 1 {
		if t.buckets[idx] < 0 {
			t.buckets[idx] = i16(slot)
			break
		}
		idx = (idx + 1) & (SMILE_HASH_CAP - 1)
	}
	return slot
}

table_get :: #force_inline proc "contextless" (t: ^StringRingTable, slot: u16) -> ([]u8, bool) {
	if slot >= t.count {
		return nil, false
	}
	n := int(t.lengths[slot])
	return t.entries[slot][:n], true
}
