package main

Alias_Map :: struct {
	parent: [MAX_VALS]i32,
	count:  i32,
}

alias_init :: proc "contextless" (am: ^Alias_Map, n: i32) {
	am.count = n
	for i: i32 = 0; i < n; i += 1 {
		am.parent[i] = i
	}
}

alias_find :: proc "contextless" (am: ^Alias_Map, x_in: i32) -> i32 {
	if x_in < 0 || x_in >= am.count do return x_in
	x := x_in
	for am.parent[x] != x {
		am.parent[x] = am.parent[am.parent[x]]
		x = am.parent[x]
	}
	return x
}

alias_merge :: proc "contextless" (am: ^Alias_Map, dst: i32, src: i32) -> bool {
	rd := alias_find(am, dst)
	rs := alias_find(am, src)
	if rd == rs do return false
	am.parent[rd] = rs
	return true
}

Copy_Prop_Stats :: struct {
	copies_eliminated: i32,
	phis_eliminated:   i32,
	rewrites:          i32,
}

// Performs SSA copy propagation and Braun-style trivial-phi elimination to fixed point.
ssa_copy_prop_and_simplify :: proc "contextless" (f: ^SSA_Func) -> Copy_Prop_Stats {
	am: Alias_Map
	alias_init(&am, f.num_vals)
	stats: Copy_Prop_Stats

	changed := true
	for changed {
		changed = false

		// 1. Fold copy instructions
		for i: i32 = 0; i < f.num_insns; i += 1 {
			ins := &f.insns[i]
			if ins.dead || ins.op != .Copy do continue
			if alias_merge(&am, ins.dst, ins.lhs) {
				changed = true
			}
			ins.dead = true
			stats.copies_eliminated += 1
		}

		// 2. Collapse trivial phis: all non-self args map to a single unique canonical value
		for pi: i32 = 0; pi < f.num_phis; pi += 1 {
			p := &f.phis[pi]
			if p.eliminated do continue

			pdst := alias_find(&am, p.dst)
			unique: i32 = -1
			trivial := true

			for ai: i32 = 0; ai < p.num_args; ai += 1 {
				arg := alias_find(&am, p.args[ai])
				if arg == pdst || arg == unique {
					continue
				}
				if unique != -1 {
					trivial = false
					break
				}
				unique = arg
			}

			if trivial && unique != -1 {
				if alias_merge(&am, p.dst, unique) {
					changed = true
				}
				p.eliminated = true
				stats.phis_eliminated += 1
			}
		}
	}

	// 3. Rewrite all surviving operands to canonical representatives
	for i: i32 = 0; i < f.num_insns; i += 1 {
		ins := &f.insns[i]
		if ins.dead do continue
		if ins.op != .Const {
			nl := alias_find(&am, ins.lhs)
			if nl != ins.lhs {
				ins.lhs = nl
				stats.rewrites += 1
			}
			nr := alias_find(&am, ins.rhs)
			if nr != ins.rhs {
				ins.rhs = nr
				stats.rewrites += 1
			}
		}
	}

	for pi: i32 = 0; pi < f.num_phis; pi += 1 {
		p := &f.phis[pi]
		if p.eliminated do continue
		for ai: i32 = 0; ai < p.num_args; ai += 1 {
			na := alias_find(&am, p.args[ai])
			if na != p.args[ai] {
				p.args[ai] = na
				stats.rewrites += 1
			}
		}
	}

	for bi: i32 = 0; bi < f.num_blocks; bi += 1 {
		b := &f.blocks[bi]
		if b.cond_val >= 0 {
			nc := alias_find(&am, b.cond_val)
			if nc != b.cond_val {
				b.cond_val = nc
				stats.rewrites += 1
			}
		}
		if b.ret_val >= 0 {
			nr := alias_find(&am, b.ret_val)
			if nr != b.ret_val {
				b.ret_val = nr
				stats.rewrites += 1
			}
		}
	}

	return stats
}
