package main

hash_join_slot_key :: #force_inline proc "contextless" (beta_id: u16, is_left: u8, join_key: i32) -> u64 {
	x := (u64(beta_id) << 40) | (u64(is_left) << 32) | u64(u32(join_key))
	x ~= x >> 30
	x *= 0xbf58476d1ce4e5b9
	x ~= x >> 27
	x *= 0x94d049bb133111eb
	return x ~ (x >> 31)
}

extract_wme_join_key :: #force_inline proc "contextless" (vm: ^ReteVM, wme_idx: u32, field: JoinField) -> i32 {
	switch field {
	case .ENTITY: return vm.wme_entity[wme_idx]
	case .VAL:    return vm.wme_val[wme_idx]
	case .TAGS:   return i32(vm.wme_tags[wme_idx])
	}
	return 0
}

extract_tok_join_key :: #force_inline proc "contextless" (tok: ^BetaToken, field: JoinField) -> i32 {
	switch field {
	case .ENTITY: return tok.entity
	case .VAL:    return tok.val
	case .TAGS:   return i32(tok.tags)
	}
	return 0
}

// Insert into open-addressed hash table for O(1) beta join lookups.
// Multi-value return: (slot_idx, inserted_ok)
beta_hash_insert :: proc "contextless" (vm: ^ReteVM, beta_id: u16, is_left: u8, join_key: i32, token_idx: u32) -> (u32, bool) {
	kh := hash_join_slot_key(beta_id, is_left, join_key)
	// Mix token_idx so multiple tokens sharing the same join_key get distinct slots
	probe_seed := kh ~ (u64(token_idx) * 0x9e3779b97f4a7c15)
	mask := u32(BETA_HASH_CAP - 1)
	idx := u32(probe_seed) & mask
	for _ in 0..<BETA_HASH_CAP {
		slot := &vm.hash_table[idx]
		if slot.state != 1 {
			slot.key_hash  = kh
			slot.beta_id   = beta_id
			slot.is_left   = is_left
			slot.state     = 1
			slot.join_key  = join_key
			slot.token_idx = token_idx
			return idx, true
		}
		idx = (idx + 1) & mask
	}
	return 0, false
}

// Creates a BetaToken in the pool, returning (token_idx, ok) via multi-value return.
alloc_beta_token :: proc "contextless" (vm: ^ReteVM, beta_id: u16, wme_idx: u16, parent_idx: i32, join_key: i32) -> (u32, bool) {
	if vm.num_tokens >= MAX_TOKENS {
		return 0, false
	}
	tidx := vm.num_tokens
	vm.num_tokens += 1
	tok := &vm.tokens[tidx]
	tok.token_id    = tidx + 1
	tok.beta_id     = beta_id
	tok.wme_idx     = wme_idx
	tok.parent_idx  = parent_idx
	tok.join_key    = join_key
	tok.entity      = vm.wme_entity[wme_idx]
	tok.val         = vm.wme_val[wme_idx]
	tok.tags        = vm.wme_tags[wme_idx]
	tok.recency_sum = vm.wme_recency[wme_idx]
	if parent_idx >= 0 {
		tok.recency_sum += vm.tokens[parent_idx].recency_sum
	}
	tok.generation  = vm.clock
	tok.alive       = 1
	return tidx, true
}

// Propagates a joined token down to child beta nodes or terminal rule agenda.
beta_emit_token :: proc "contextless" (vm: ^ReteVM, beta_id: u16, tok_idx: u32) -> u32 {
	b := &vm.betas[beta_id]
	joins: u32 = 0
	if b.terminal_rule >= 0 {
		rid := u16(b.terminal_rule)
		r := &vm.rules[rid]
		prio := (u64(u32(r.salience + 1000)) << 32) | (u64(r.specificity) << 20) | u64(vm.tokens[tok_idx].recency_sum & 0xFFFFF)
		_ = agenda_push(vm, Activation{
			priority   = prio,
			rule_id    = rid,
			token_idx  = tok_idx,
			generation = vm.tokens[tok_idx].generation,
		})
		joins += 1
	}
	if b.child_beta_0 >= 0 {
		joins += beta_left_activate(vm, u16(b.child_beta_0), tok_idx)
	}
	if b.child_beta_1 >= 0 {
		joins += beta_left_activate(vm, u16(b.child_beta_1), tok_idx)
	}
	return joins
}

// Left-activates a BetaNode with a parent token, probing right alpha memory.
beta_left_activate :: proc "contextless" (vm: ^ReteVM, beta_id: u16, parent_tok_idx: u32) -> u32 {
	b := &vm.betas[beta_id]
	ptok := &vm.tokens[parent_tok_idx]
	if ptok.alive == 0 { return 0 }

	lkey := extract_tok_join_key(ptok, b.left_field)
	_, _ = beta_hash_insert(vm, beta_id, 1, lkey, parent_tok_idx)

	ra := &vm.alphas[b.right_alpha_id]
	joins: u32 = 0
	for w in 0..<WME_WORDS {
		bits := ra.bitmask[w]
		for bits != 0 {
			bit := bits & (~bits + 1)
			lane: u32 = 0
			tmp := bit
			for tmp > 1 {
				tmp >>= 1
				lane += 1
			}
			wme_idx := u32(w) * 32 + lane
			bits ~= bit

			if vm.wme_alive[wme_idx] == 0 { continue }
			rkey := extract_wme_join_key(vm, wme_idx, b.right_field)
			if rkey == lkey {
				new_idx, ok := alloc_beta_token(vm, beta_id, u16(wme_idx), i32(parent_tok_idx), lkey)
				if ok {
					vm.beta_matches += 1
					joins += 1 + beta_emit_token(vm, beta_id, new_idx)
				}
			}
		}
	}
	return joins
}

// Right-activates a BetaNode with a newly asserted WME matching right_alpha_id.
beta_right_activate :: proc "contextless" (vm: ^ReteVM, beta_id: u16, wme_idx: u32) -> u32 {
	b := &vm.betas[beta_id]
	rkey := extract_wme_join_key(vm, wme_idx, b.right_field)
	joins: u32 = 0

	if b.is_root_left {
		la := &vm.alphas[b.left_id]
		for w in 0..<WME_WORDS {
			bits := la.bitmask[w]
			for bits != 0 {
				bit := bits & (~bits + 1)
				lane: u32 = 0
				tmp := bit
				for tmp > 1 {
					tmp >>= 1
					lane += 1
				}
				lwme := u32(w) * 32 + lane
				bits ~= bit

				if vm.wme_alive[lwme] == 0 || lwme == wme_idx { continue }
				lkey := extract_wme_join_key(vm, lwme, b.left_field)
				if lkey == rkey {
					// Create root-left wrapper token + joined token
					ltok, ok1 := alloc_beta_token(vm, beta_id, u16(lwme), -1, lkey)
					if ok1 {
						jtok, ok2 := alloc_beta_token(vm, beta_id, u16(wme_idx), i32(ltok), rkey)
						if ok2 {
							vm.beta_matches += 1
							joins += 1 + beta_emit_token(vm, beta_id, jtok)
						}
					}
				}
			}
		}
	} else {
		// Scan matching left tokens in beta[b.left_id]
		for t in 0..<vm.num_tokens {
			tok := &vm.tokens[t]
			if tok.alive == 0 || tok.beta_id != b.left_id { continue }
			lkey := extract_tok_join_key(tok, b.left_field)
			if lkey == rkey {
				jtok, ok := alloc_beta_token(vm, beta_id, u16(wme_idx), i32(t), rkey)
				if ok {
					vm.beta_matches += 1
					joins += 1 + beta_emit_token(vm, beta_id, jtok)
				}
			}
		}
	}
	return joins
}

// Left-activates root beta nodes when a WME enters their left alpha memory.
beta_root_left_activate :: proc "contextless" (vm: ^ReteVM, beta_id: u16, lwme: u32) -> u32 {
	b := &vm.betas[beta_id]
	if !b.is_root_left { return 0 }
	lkey := extract_wme_join_key(vm, lwme, b.left_field)
	ra := &vm.alphas[b.right_alpha_id]
	joins: u32 = 0
	for w in 0..<WME_WORDS {
		bits := ra.bitmask[w]
		for bits != 0 {
			bit := bits & (~bits + 1)
			lane: u32 = 0
			tmp := bit
			for tmp > 1 {
				tmp >>= 1
				lane += 1
			}
			rwme := u32(w) * 32 + lane
			bits ~= bit

			if vm.wme_alive[rwme] == 0 || rwme == lwme { continue }
			rkey := extract_wme_join_key(vm, rwme, b.right_field)
			if rkey == lkey {
				ltok, ok1 := alloc_beta_token(vm, beta_id, u16(lwme), -1, lkey)
				if ok1 {
					jtok, ok2 := alloc_beta_token(vm, beta_id, u16(rwme), i32(ltok), rkey)
					if ok2 {
						vm.beta_matches += 1
						joins += 1 + beta_emit_token(vm, beta_id, jtok)
					}
				}
			}
		}
	}
	return joins
}

// Asserts a new WME into working memory, runs SIMD alpha filtering & beta joins.
// Multi-value return: (wme_slot_idx, total_beta_joins)
rete_assert_wme :: proc "contextless" (vm: ^ReteVM, entity: i32, attr: i32, val: i32, tags: u32) -> (u32, u32) {
	// Find dead slot or append
	slot: u32 = 0xFFFFFFFF
	for i in 0..<vm.wme_count {
		if vm.wme_alive[i] == 0 {
			slot = i
			break
		}
	}
	if slot == 0xFFFFFFFF {
		if vm.wme_count >= MAX_WMES {
			// Evict oldest slot cyclically to keep bounded working memory
			slot = vm.clock % MAX_WMES
			_, _ = rete_retract_slot(vm, slot)
		} else {
			slot = vm.wme_count
			vm.wme_count += 1
		}
	}

	vm.clock += 1
	vm.next_wme_id += 1
	vm.total_asserts += 1

	vm.wme_id[slot]      = vm.next_wme_id
	vm.wme_entity[slot]  = entity
	vm.wme_attr[slot]    = attr
	vm.wme_val[slot]     = val
	vm.wme_tags[slot]    = tags
	vm.wme_recency[slot] = vm.clock
	vm.wme_alive[slot]   = 1

	_, alpha_hits := alpha_filter_single_wme(vm, slot)
	if alpha_hits == 0 {
		return slot, 0
	}

	word_idx := slot >> 5
	bit_mask := u32(1) << (slot & 31)
	total_joins: u32 = 0

	for b_idx in 0..<vm.num_betas {
		b := &vm.betas[b_idx]
		if b.is_root_left && (vm.alphas[b.left_id].bitmask[word_idx] & bit_mask) != 0 {
			total_joins += beta_root_left_activate(vm, u16(b_idx), slot)
		}
		if (vm.alphas[b.right_alpha_id].bitmask[word_idx] & bit_mask) != 0 {
			total_joins += beta_right_activate(vm, u16(b_idx), slot)
		}
	}

	return slot, total_joins
}

// Retracts a WME slot from alpha memories and cascades tombstones through beta tokens.
// Multi-value return: (retracted_tokens, ok)
rete_retract_slot :: proc "contextless" (vm: ^ReteVM, slot: u32) -> (u32, bool) {
	if slot >= vm.wme_count || vm.wme_alive[slot] == 0 {
		return 0, false
	}
	vm.wme_alive[slot] = 0
	vm.total_retracts += 1

	word_idx := slot >> 5
	bit_mask := u32(1) << (slot & 31)
	for a_idx in 0..<vm.num_alphas {
		if (vm.alphas[a_idx].bitmask[word_idx] & bit_mask) != 0 {
			vm.alphas[a_idx].bitmask[word_idx] &= ~bit_mask
			if vm.alphas[a_idx].match_count > 0 {
				vm.alphas[a_idx].match_count -= 1
			}
		}
	}

	killed: u32 = 0
	for t in 0..<vm.num_tokens {
		tok := &vm.tokens[t]
		if tok.alive == 0 { continue }
		if u32(tok.wme_idx) == slot {
			tok.alive = 0
			killed += 1
		} else if tok.parent_idx >= 0 && vm.tokens[tok.parent_idx].alive == 0 {
			tok.alive = 0
			killed += 1
		}
	}
	return killed, true
}
