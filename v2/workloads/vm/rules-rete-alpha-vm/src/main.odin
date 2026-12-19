package main

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv1a64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

reset_vm :: proc "contextless" (vm: ^ReteVM) {
	vm.wme_count      = 0
	vm.next_wme_id    = 0
	vm.clock          = 0
	vm.num_alphas     = 0
	vm.num_betas      = 0
	vm.num_tokens     = 0
	vm.num_rules      = 0
	vm.num_actions    = 0
	vm.agenda_len     = 0
	vm.total_asserts  = 0
	vm.total_retracts = 0
	vm.total_fires    = 0
	vm.alpha_checks   = 0
	vm.beta_matches   = 0
	vm.domain_score   = 0

	for i in 0..<MAX_WMES {
		vm.wme_alive[i] = 0
	}
	for i in 0..<BETA_HASH_CAP {
		vm.hash_table[i].state = 0
	}
	for i in 0..<MAX_RULES {
		vm.rule_fires[i] = 0
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	vm := &g_vm
	reset_vm(vm)
	compile_rulebase(vm)

	rng: u64 = 0x517cc1b727220a95
	checksum: u64 = 14695981039346656037
	recent_slots: [64]u32
	recent_head: u32 = 0

	// Stream 48 episodes of telemetry assertions, periodic retractions, and Rete agenda resolution
	for ep in 0..<48 {
		for k in 0..<24 {
			r := splitmix64(&rng)
			entity := i32((r & 31) + 1)
			attr_sel := (r >> 8) % 8
			attr := i32(ATTR_CPU_TEMP)
			val := i32(((r >> 16) % 120))
			tags := TAG_PROD

			switch attr_sel {
			case 0:
				attr = ATTR_CPU_TEMP
				val = 65 + i32((r >> 16) % 40)
				if (r & 0x40) != 0 { tags |= TAG_CRIT }
			case 1:
				attr = ATTR_CPU_LOAD
				val = 50 + i32((r >> 16) % 50)
			case 2:
				attr = ATTR_NET_LOSS
				val = i32((r >> 16) % 60)
			case 3:
				attr = ATTR_LINK_FLAP
				val = i32((r >> 16) % 10)
				tags |= TAG_EDGE
			case 4:
				attr = ATTR_POWER_DRAW
				val = 380 + i32((r >> 16) % 160)
				tags |= TAG_CRIT
			case 5:
				attr = ATTR_AUTH_FAIL
				val = i32((r >> 16) % 12)
			case 6:
				attr = ATTR_GEO_RISK
				val = 40 + i32((r >> 16) % 60)
				tags |= TAG_EDGE
			case 7:
				attr = ATTR_COOL_OK
				val = ((ep + k) % 5 == 0) ? 1 : 0
			}

			slot, joins := rete_assert_wme(vm, entity, attr, val, tags)
			recent_slots[recent_head & 63] = slot
			recent_head += 1
			checksum = fnv1a64(checksum, u64(joins))

			if (k & 3) == 3 {
				old_slot := recent_slots[(recent_head - 9) & 63]
				killed, ok := rete_retract_slot(vm, old_slot)
				if ok {
					checksum = fnv1a64(checksum, u64(killed))
				}
			}
		}

		// Periodically refresh alpha memories with 4-wide SIMD scan
		if (ep & 7) == 0 {
			for a in 0..<vm.num_alphas {
				groups, total := alpha_rebuild_scan_simd(vm, a)
				checksum = fnv1a64(checksum, (u64(groups) << 16) | u64(total))
			}
		}

		fired, derived := agenda_run_cycles(vm, 24)
		checksum = fnv1a64(checksum, (u64(fired) << 32) | u64(derived))
	}

	// Final agenda drain
	fired_end, derived_end := agenda_run_cycles(vm, 64)
	checksum = fnv1a64(checksum, (u64(fired_end) << 32) | u64(derived_end))

	// Fold VM telemetry & final live WMEs
	checksum = fnv1a64(checksum, vm.total_asserts)
	checksum = fnv1a64(checksum, vm.total_retracts)
	checksum = fnv1a64(checksum, vm.total_fires)
	checksum = fnv1a64(checksum, vm.beta_matches)
	checksum = fnv1a64(checksum, u64(vm.domain_score))
	for i in 0..<vm.num_rules {
		checksum = fnv1a64(checksum, u64(vm.rule_fires[i]))
	}
	for i in 0..<vm.wme_count {
		if vm.wme_alive[i] != 0 {
			checksum = fnv1a64(checksum, u64(u32(vm.wme_entity[i])) | (u64(u32(vm.wme_val[i])) << 32))
		}
	}

	return checksum
}
