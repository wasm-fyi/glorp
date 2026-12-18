package main

MAX_REGS   :: 64
MAX_COPIES :: 64
MAX_MOVES  :: 128

Par_Copy :: struct {
	dst: u8,
	src: u8,
}

Seq_Move :: struct {
	dst: u8,
	src: u8,
}

// Converts simultaneous parallel copies into a valid sequential move list using
// scratch register `tmp_reg` to break swap/permutation cycles (lost-copy & swap-problem safe).
sequentialize_parallel_copies :: proc "contextless" (
	copies: []Par_Copy,
	tmp_reg: u8,
	out_moves: []Seq_Move,
) -> (move_count: i32, ok: bool) {
	if len(copies) > MAX_COPIES do return 0, false

	pending: [MAX_COPIES]Par_Copy
	done: [MAX_COPIES]bool
	in_use: [MAX_REGS + 1]i32

	n := i32(len(copies))
	rem: i32 = 0
	for i: i32 = 0; i < n; i += 1 {
		c := copies[i]
		if c.dst == c.src {
			done[i] = true
			continue
		}
		if int(c.dst) >= MAX_REGS || int(c.src) >= MAX_REGS do return 0, false
		pending[i] = c
		done[i] = false
		in_use[c.src] += 1
		rem += 1
	}

	mc: i32 = 0
	for rem > 0 {
		// Find a ready copy whose destination is not currently read by any pending copy
		ready_idx: i32 = -1
		for i: i32 = 0; i < n; i += 1 {
			if !done[i] && in_use[pending[i].dst] == 0 {
				ready_idx = i
				break
			}
		}

		if ready_idx >= 0 {
			c := pending[ready_idx]
			if int(mc) >= len(out_moves) do return 0, false
			out_moves[mc] = Seq_Move{dst = c.dst, src = c.src}
			mc += 1
			in_use[c.src] -= 1
			done[ready_idx] = true
			rem -= 1
		} else {
			// Every remaining copy's dst is read by another pending copy (pure cycle).
			// Break the cycle by saving dst into tmp_reg and retargeting readers to tmp_reg.
			pick: i32 = -1
			for i: i32 = 0; i < n; i += 1 {
				if !done[i] {
					pick = i
					break
				}
			}
			if pick < 0 do return 0, false

			saved := pending[pick].dst
			if int(mc) >= len(out_moves) do return 0, false
			out_moves[mc] = Seq_Move{dst = tmp_reg, src = saved}
			mc += 1

			for i: i32 = 0; i < n; i += 1 {
				if !done[i] && pending[i].src == saved {
					pending[i].src = tmp_reg
					in_use[saved] -= 1
					in_use[tmp_reg] += 1
				}
			}
		}
	}

	return mc, true
}

// Verifies sequential move list against simultaneous parallel semantics on an initial register file.
verify_parallel_copy_seq :: proc "contextless" (
	copies: []Par_Copy,
	moves: []Seq_Move,
	init_regs: []u64,
) -> bool {
	if len(init_regs) > MAX_REGS + 1 do return false
	expected: [MAX_REGS + 1]u64
	actual: [MAX_REGS + 1]u64
	for i in 0..<len(init_regs) {
		expected[i] = init_regs[i]
		actual[i] = init_regs[i]
	}

	for c in copies {
		expected[c.dst] = init_regs[c.src]
	}
	for m in moves {
		actual[m.dst] = actual[m.src]
	}

	for i in 0..<MAX_REGS {
		if expected[i] != actual[i] do return false
	}
	return true
}
