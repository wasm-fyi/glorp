package main

import "core:mem"
import "core:simd"

SLAB_SLOTS :: 256
ARENA_BYTES :: 65536
OPAQUE_RING_CAP :: 64

SlabEntryState :: enum u8 {
	Empty     = 0,
	Occupied  = 1,
	Tombstone = 2,
}

SlabItem :: struct {
	state:       SlabEntryState,
	key_hash:    u64,
	key_off:     u32,
	key_len:     u16,
	val_off:     u32,
	val_len:     u32,
	flags:       u32,
	cas:         u64,
	expire_tick: u64,
	hits:        u32,
}

SlabStore :: struct {
	items:      [SLAB_SLOTS]SlabItem,
	arena:      [ARENA_BYTES]u8,
	arena_head: u32,
	next_cas:   u64,
	now_tick:   u64,
	evictions:  u32,
}

OpaqueEntry :: struct {
	is_binary: bool,
	opcode:    u8,
	opaque:    u32,
	status:    u16,
	resp_off:  u32,
	resp_len:  u32,
}

OpaqueRing :: struct {
	entries: [OPAQUE_RING_CAP]OpaqueEntry,
	head:    u32,
	tail:    u32,
	count:   u32,
}

slab_init :: proc "contextless" (s: ^SlabStore) {
	mem.zero(s, size_of(SlabStore))
	s.next_cas = 1000
	s.now_tick = 100
}

opaque_ring_init :: proc "contextless" (r: ^OpaqueRing) {
	mem.zero(r, size_of(OpaqueRing))
}

opaque_ring_push :: proc "contextless" (r: ^OpaqueRing, e: OpaqueEntry) {
	if r.count == OPAQUE_RING_CAP {
		r.tail = (r.tail + 1) & (OPAQUE_RING_CAP - 1)
		r.count -= 1
	}
	r.entries[r.head] = e
	r.head = (r.head + 1) & (OPAQUE_RING_CAP - 1)
	r.count += 1
}

hash_key_fnv64 :: proc "contextless" (key: []u8) -> u64 {
	h: u64 = 14695981039346656037
	for i := 0; i < len(key); i += 1 {
		h ~= u64(key[i])
		h *= 1099511628211
	}
	return h
}

keys_equal_simd :: proc "contextless" (a: []u8, b: []u8) -> bool {
	if len(a) != len(b) {
		return false
	}
	n := len(a)
	i := 0
	for i + 16 <= n {
		va := U8x16{
			a[i+0], a[i+1], a[i+2], a[i+3], a[i+4], a[i+5], a[i+6], a[i+7],
			a[i+8], a[i+9], a[i+10], a[i+11], a[i+12], a[i+13], a[i+14], a[i+15],
		}
		vb := U8x16{
			b[i+0], b[i+1], b[i+2], b[i+3], b[i+4], b[i+5], b[i+6], b[i+7],
			b[i+8], b[i+9], b[i+10], b[i+11], b[i+12], b[i+13], b[i+14], b[i+15],
		}
		diff := va ~ vb
		if simd.reduce_or(diff) != 0 {
			return false
		}
		i += 16
	}
	for ; i < n; i += 1 {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

slab_alloc :: proc "contextless" (s: ^SlabStore, size: u32) -> u32 {
	if s.arena_head + size > ARENA_BYTES {
		s.arena_head = 0
		s.evictions += 1
	}
	off := s.arena_head
	s.arena_head += size
	return off
}

slab_find :: proc "contextless" (s: ^SlabStore, key: []u8) -> int {
	h := hash_key_fnv64(key)
	base := int(h & (SLAB_SLOTS - 1))
	for step := 0; step < SLAB_SLOTS; step += 1 {
		idx := (base + step) & (SLAB_SLOTS - 1)
		it := &s.items[idx]
		if it.state == .Empty {
			return -1
		}
		if it.state == .Occupied && it.key_hash == h {
			kslice := s.arena[it.key_off : it.key_off + u32(it.key_len)]
			if keys_equal_simd(kslice, key) {
				if it.expire_tick != 0 && it.expire_tick <= s.now_tick {
					it.state = .Tombstone
					s.evictions += 1
					return -1
				}
				return idx
			}
		}
	}
	return -1
}

slab_upsert :: proc "contextless" (
	s: ^SlabStore,
	key: []u8,
	val: []u8,
	flags: u32,
	ttl: u32,
	expected_cas: u64,
	mode: u8, // 'S'=set, 'A'=add, 'R'=replace
) -> (ok: bool, status: BinStatus, new_cas: u64) {
	idx := slab_find(s, key)
	if mode == 'A' && idx >= 0 {
		return false, .KeyExists, 0
	}
	if mode == 'R' && idx < 0 {
		return false, .KeyNotFound, 0
	}
	if expected_cas != 0 {
		if idx < 0 {
			return false, .KeyNotFound, 0
		}
		if s.items[idx].cas != expected_cas {
			return false, .KeyExists, 0
		}
	}

	if idx < 0 {
		h := hash_key_fnv64(key)
		base := int(h & (SLAB_SLOTS - 1))
		for step := 0; step < SLAB_SLOTS; step += 1 {
			cand := (base + step) & (SLAB_SLOTS - 1)
			if s.items[cand].state != .Occupied {
				idx = cand
				break
			}
		}
		if idx < 0 {
			idx = base
			s.evictions += 1
		}
		koff := slab_alloc(s, u32(len(key)))
		copy(s.arena[koff : koff + u32(len(key))], key)
		s.items[idx].state = .Occupied
		s.items[idx].key_hash = h
		s.items[idx].key_off = koff
		s.items[idx].key_len = u16(len(key))
		s.items[idx].hits = 0
	}

	voff := slab_alloc(s, u32(len(val)))
	if len(val) > 0 {
		copy(s.arena[voff : voff + u32(len(val))], val)
	}
	s.next_cas += 1
	it := &s.items[idx]
	it.val_off = voff
	it.val_len = u32(len(val))
	it.flags = flags
	it.cas = s.next_cas
	it.expire_tick = 0 if ttl == 0 else (s.now_tick + u64(ttl))
	return true, .Ok, it.cas
}

slab_delete :: proc "contextless" (s: ^SlabStore, key: []u8, expected_cas: u64) -> BinStatus {
	idx := slab_find(s, key)
	if idx < 0 {
		return .KeyNotFound
	}
	if expected_cas != 0 && s.items[idx].cas != expected_cas {
		return .KeyExists
	}
	s.items[idx].state = .Tombstone
	return .Ok
}
