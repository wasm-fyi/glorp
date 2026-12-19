package main

// Push an activation onto the conflict-set binary max-heap.
agenda_push :: proc "contextless" (vm: ^ReteVM, act: Activation) -> bool {
	if vm.agenda_len >= MAX_AGENDA {
		return false
	}
	idx := vm.agenda_len
	vm.agenda_len += 1
	vm.agenda[idx] = act

	for idx > 0 {
		parent := (idx - 1) >> 1
		if vm.agenda[parent].priority >= vm.agenda[idx].priority {
			break
		}
		tmp := vm.agenda[parent]
		vm.agenda[parent] = vm.agenda[idx]
		vm.agenda[idx] = tmp
		idx = parent
	}
	return true
}

// Pop highest-priority activation from the conflict-set max-heap.
// Multi-value return: (activation, ok)
agenda_pop :: proc "contextless" (vm: ^ReteVM) -> (Activation, bool) {
	if vm.agenda_len == 0 {
		return Activation{}, false
	}
	top := vm.agenda[0]
	vm.agenda_len -= 1
	if vm.agenda_len > 0 {
		vm.agenda[0] = vm.agenda[vm.agenda_len]
		idx: u32 = 0
		n := vm.agenda_len
		for {
			left := idx * 2 + 1
			if left >= n { break }
			best := left
			right := left + 1
			if right < n && vm.agenda[right].priority > vm.agenda[left].priority {
				best = right
			}
			if vm.agenda[idx].priority >= vm.agenda[best].priority {
				break
			}
			tmp := vm.agenda[idx]
			vm.agenda[idx] = vm.agenda[best]
			vm.agenda[best] = tmp
			idx = best
		}
	}
	return top, true
}

// Validates that an activation's token chain is still alive (no retracted WMEs).
is_token_chain_alive :: proc "contextless" (vm: ^ReteVM, tok_idx: u32) -> bool {
	cur := i32(tok_idx)
	steps := 0
	for cur >= 0 && steps < 8 {
		tok := &vm.tokens[cur]
		if tok.alive == 0 { return false }
		if vm.wme_alive[tok.wme_idx] == 0 {
			tok.alive = 0
			return false
		}
		cur = tok.parent_idx
		steps += 1
	}
	return true
}

// Executes up to `max_fires` highest-priority rule activations on the agenda.
// Returns (fired_count, derived_asserts) via multi-value return.
agenda_run_cycles :: proc "contextless" (vm: ^ReteVM, max_fires: u32) -> (u32, u32) {
	fired: u32 = 0
	derived: u32 = 0

	for fired < max_fires {
		act, ok := agenda_pop(vm)
		if !ok { break }
		if !is_token_chain_alive(vm, act.token_idx) { continue }

		r := &vm.rules[act.rule_id]
		if vm.rule_fires[act.rule_id] >= r.fire_limit { continue }

		vm.rule_fires[act.rule_id] += 1
		vm.total_fires += 1
		fired += 1

		tok := &vm.tokens[act.token_idx]
		right_wme := u32(tok.wme_idx)
		entity := tok.entity
		val_base := tok.val

		// Execute compiled rule RHS action bytecode
		start := u32(r.action_start)
		end := start + u32(r.action_len)
		for pc := start; pc < end; pc += 1 {
			a := &vm.actions[pc]
			switch a.op {
			case .ASSERT_DERIVED:
				_, _ = rete_assert_wme(vm, entity, a.attr, val_base + a.val, a.tag_bits)
				derived += 1
			case .RETRACT_RIGHT:
				_, _ = rete_retract_slot(vm, right_wme)
			case .RETRACT_PARENT:
				if tok.parent_idx >= 0 {
					pw := u32(vm.tokens[tok.parent_idx].wme_idx)
					_, _ = rete_retract_slot(vm, pw)
				}
			case .MODIFY_ADD:
				if vm.wme_alive[right_wme] != 0 {
					old_e := vm.wme_entity[right_wme]
					old_attr := vm.wme_attr[right_wme]
					old_val := vm.wme_val[right_wme]
					old_tags := vm.wme_tags[right_wme]
					_, _ = rete_retract_slot(vm, right_wme)
					_, _ = rete_assert_wme(vm, old_e, old_attr, old_val + a.val, old_tags | a.tag_bits)
				}
			case .ACCUM_SCORE:
				vm.domain_score += i64(a.val) + i64(val_base)
			}
		}
	}

	return fired, derived
}
