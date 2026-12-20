package raft

import "core:simd"

FsmState :: struct {
	kv_vals:    [KV_SLOTS]i64,
	kv_present: [KV_SLOTS]u8,
	applied_n:  u32,
	acc_hash:   u64,
}

fsm_reset :: proc "contextless" (f: ^FsmState) {
	for i := 0; i < KV_SLOTS; i += 1 {
		f.kv_vals[i] = 0
		f.kv_present[i] = 0
	}
	f.applied_n = 0
	f.acc_hash = 0xcbf29ce484222325
}

fsm_apply :: proc "contextless" (f: ^FsmState, e: ^LogEntry) {
	slot := e.key & (KV_SLOTS - 1)
	switch e.op {
	case .Noop:
		// barrier entry
	case .Set:
		f.kv_vals[slot] = e.val
		f.kv_present[slot] = 1
	case .Add:
		if f.kv_present[slot] == 0 {
			f.kv_present[slot] = 1
			f.kv_vals[slot] = e.val
		} else {
			f.kv_vals[slot] += e.val
		}
	case .Cas:
		if f.kv_present[slot] != 0 && f.kv_vals[slot] == e.cas_exp {
			f.kv_vals[slot] = e.val
		}
	case .Del:
		f.kv_vals[slot] = 0
		f.kv_present[slot] = 0
	}
	f.applied_n += 1
}

fsm_take_snapshot :: proc "contextless" (f: ^FsmState, last_idx: u32, last_term: u32) -> SnapshotState {
	s: SnapshotState
	s.last_index = last_idx
	s.last_term = last_term
	s.applied_n = f.applied_n
	for i := 0; i < KV_SLOTS; i += 1 {
		s.kv_vals[i] = f.kv_vals[i]
		s.kv_present[i] = f.kv_present[i]
	}
	return s
}

fsm_install_snapshot :: proc "contextless" (f: ^FsmState, s: ^SnapshotState) {
	for i := 0; i < KV_SLOTS; i += 1 {
		f.kv_vals[i] = s.kv_vals[i]
		f.kv_present[i] = s.kv_present[i]
	}
	f.applied_n = s.applied_n
}

// SIMD128 state machine digest over the entire KV store
fsm_digest :: proc "contextless" (f: ^FsmState) -> u64 {
	acc := #simd[4]u32{0x9e3779b9, 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2f}
	mul := #simd[4]u32{0x45d9f3b, 0x119de1f3, 0x3335b369, 0x6b329b6d}
	for i := 0; i < KV_SLOTS; i += 2 {
		v0 := u64(f.kv_vals[i])
		v1 := u64(f.kv_vals[i + 1])
		p0 := u32(f.kv_present[i])
		p1 := u32(f.kv_present[i + 1])
		vec := #simd[4]u32{
			u32(v0 & 0xFFFFFFFF) ~ (p0 * 0x12345),
			u32(v0 >> 32),
			u32(v1 & 0xFFFFFFFF) ~ (p1 * 0x6789a),
			u32(v1 >> 32),
		}
		acc = (acc ~ vec) * mul
	}
	lo := u64(simd.extract(acc, 0)) | (u64(simd.extract(acc, 1)) << 32)
	hi := u64(simd.extract(acc, 2)) | (u64(simd.extract(acc, 3)) << 32)
	return lo ~ (hi * 0x9e3779b97f4a7c15) ~ u64(f.applied_n)
}
