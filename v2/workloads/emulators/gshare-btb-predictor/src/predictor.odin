package main

PHT_SIZE :: 4096
PHT_MASK :: PHT_SIZE - 1
BTB_SETS :: 128
BTB_WAYS :: 2
RAS_SIZE :: 16

BranchKind :: enum u8 {
	COND     = 0,
	UNCOND   = 1,
	CALL     = 2,
	RET      = 3,
	INDIRECT = 4,
}

BtbEntry :: struct {
	valid:  bool,
	kind:   BranchKind,
	tag:    u32,
	target: u32,
}

Checkpoint :: struct {
	ghr:      u32,
	ras_tos:  u32,
	ras_buf:  [RAS_SIZE]u32,
}

Prediction :: struct {
	taken:      bool,
	target:     u32,
	btb_hit:    bool,
	pht_idx:    u32,
	ckpt:       Checkpoint,
}

PredStats :: struct {
	total_branches:   u64,
	dir_correct:      u64,
	dir_mispred:      u64,
	btb_hits:         u64,
	btb_misses:       u64,
	target_mispred:   u64,
	ras_hits:         u64,
	ras_mispred:      u64,
	pipeline_flushes: u64,
}

GShareBtbUnit :: struct {
	pht:     [PHT_SIZE]u8, // 2-bit saturating counters (0..3, init 1 = Weak NT)
	btb:     [BTB_SETS][BTB_WAYS]BtbEntry,
	btb_lru: [BTB_SETS]u8, // 0 or 1 indicates LRU way
	ghr:     u32,          // 12-bit Global History Register
	ras:     [RAS_SIZE]u32,
	ras_tos: u32,
	stats:   PredStats,
}

g_pred: GShareBtbUnit

predictor_reset :: proc "contextless" (u: ^GShareBtbUnit) {
	for i in 0 ..< PHT_SIZE {
		u.pht[i] = 1 // Weakly Not-Taken
	}
	for s in 0 ..< BTB_SETS {
		u.btb_lru[s] = 0
		for w in 0 ..< BTB_WAYS {
			u.btb[s][w] = {}
		}
	}
	u.ghr = 0
	u.ras_tos = 0
	for i in 0 ..< RAS_SIZE {
		u.ras[i] = 0
	}
	u.stats = {}
}

gshare_index :: #force_inline proc "contextless" (pc: u32, ghr: u32) -> u32 {
	return ((pc >> 2) ~ ghr) & PHT_MASK
}

btb_lookup :: proc "contextless" (u: ^GShareBtbUnit, pc: u32) -> (hit: bool, way: int, entry: BtbEntry) {
	set := (pc >> 2) & (BTB_SETS - 1)
	tag := pc >> 9
	for w in 0 ..< BTB_WAYS {
		e := u.btb[set][w]
		if e.valid && e.tag == tag {
			u.btb_lru[set] = u8(w ~ 1)
			return true, w, e
		}
	}
	return false, 0, {}
}

btb_update :: proc "contextless" (u: ^GShareBtbUnit, pc: u32, target: u32, kind: BranchKind) {
	set := (pc >> 2) & (BTB_SETS - 1)
	tag := pc >> 9
	for w in 0 ..< BTB_WAYS {
		if u.btb[set][w].valid && u.btb[set][w].tag == tag {
			u.btb[set][w].target = target
			u.btb[set][w].kind = kind
			u.btb_lru[set] = u8(w ~ 1)
			return
		}
	}
	// Prefer invalid way, otherwise LRU way
	victim := int(u.btb_lru[set])
	for w in 0 ..< BTB_WAYS {
		if !u.btb[set][w].valid {
			victim = w
			break
		}
	}
	u.btb[set][victim] = BtbEntry{
		valid  = true,
		kind   = kind,
		tag    = tag,
		target = target,
	}
	u.btb_lru[set] = u8(victim ~ 1)
}

predictor_predict :: proc "contextless" (u: ^GShareBtbUnit, pc: u32) -> Prediction {
	// Save checkpoint before speculative GHR/RAS update
	ckpt := Checkpoint{
		ghr     = u.ghr,
		ras_tos = u.ras_tos,
	}
	for i in 0 ..< RAS_SIZE {
		ckpt.ras_buf[i] = u.ras[i]
	}

	pidx := gshare_index(pc, u.ghr)
	btb_hit, _, entry := btb_lookup(u, pc)

	taken := false
	pred_target := pc + 4

	if btb_hit {
		switch entry.kind {
		case .UNCOND, .INDIRECT:
			taken = true
			pred_target = entry.target
		case .CALL:
			taken = true
			pred_target = entry.target
			u.ras_tos = (u.ras_tos + 1) & (RAS_SIZE - 1)
			u.ras[u.ras_tos] = pc + 4
		case .RET:
			taken = true
			pred_target = u.ras[u.ras_tos]
			u.ras_tos = (u.ras_tos - 1) & (RAS_SIZE - 1)
		case .COND:
			taken = u.pht[pidx] >= 2
			if taken {
				pred_target = entry.target
			}
			// Speculatively shift GHR
			u.ghr = ((u.ghr << 1) | u32(1 if taken else 0)) & PHT_MASK
		}
	} else {
		// BTB miss defaults to fall-through (not taken)
		taken = false
		pred_target = pc + 4
	}

	return Prediction{
		taken   = taken,
		target  = pred_target,
		btb_hit = btb_hit,
		pht_idx = pidx,
		ckpt    = ckpt,
	}
}

predictor_resolve :: proc "contextless" (
	u: ^GShareBtbUnit,
	pc: u32,
	kind: BranchKind,
	actual_taken: bool,
	actual_target: u32,
	pred: Prediction,
) {
	u.stats.total_branches += 1
	if pred.btb_hit {
		u.stats.btb_hits += 1
	} else {
		u.stats.btb_misses += 1
	}

	expected_next := actual_target if actual_taken else (pc + 4)
	dir_ok := pred.taken == actual_taken
	target_ok := pred.target == expected_next

	if dir_ok {
		u.stats.dir_correct += 1
	} else {
		u.stats.dir_mispred += 1
	}

	if kind == .RET {
		if target_ok {
			u.stats.ras_hits += 1
		} else {
			u.stats.ras_mispred += 1
		}
	} else if actual_taken && !target_ok {
		u.stats.target_mispred += 1
	}

	// Update 2-bit saturating counter for conditional branches
	if kind == .COND {
		ctr := u.pht[pred.pht_idx]
		if actual_taken {
			if ctr < 3 do u.pht[pred.pht_idx] = ctr + 1
		} else {
			if ctr > 0 do u.pht[pred.pht_idx] = ctr - 1
		}
	}

	// Allocate/update BTB whenever branch is taken or unconditional
	if actual_taken || kind != .COND {
		btb_update(u, pc, actual_target, kind)
	}

	// On misprediction (direction or target), restore speculative checkpoint & repair architectural GHR/RAS
	if !dir_ok || !target_ok {
		u.stats.pipeline_flushes += 1
		u.ghr = pred.ckpt.ghr
		u.ras_tos = pred.ckpt.ras_tos
		for i in 0 ..< RAS_SIZE {
			u.ras[i] = pred.ckpt.ras_buf[i]
		}
		if kind == .COND {
			u.ghr = ((u.ghr << 1) | u32(1 if actual_taken else 0)) & PHT_MASK
		} else if kind == .CALL {
			u.ras_tos = (u.ras_tos + 1) & (RAS_SIZE - 1)
			u.ras[u.ras_tos] = pc + 4
		} else if kind == .RET {
			u.ras_tos = (u.ras_tos - 1) & (RAS_SIZE - 1)
		}
	}
}
