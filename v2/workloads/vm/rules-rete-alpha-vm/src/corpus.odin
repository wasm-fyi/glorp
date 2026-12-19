package main

// Fact attributes for distributed cluster & telemetry rulebase
ATTR_CPU_TEMP    :: 1
ATTR_CPU_LOAD    :: 2
ATTR_NET_LOSS    :: 3
ATTR_LINK_FLAP   :: 4
ATTR_POWER_DRAW  :: 5
ATTR_AUTH_FAIL   :: 6
ATTR_GEO_RISK    :: 7
ATTR_THERM_ALERT :: 8
ATTR_DRAIN_ROUTE :: 9
ATTR_SHED_LOAD   :: 10
ATTR_LOCK_ACCT   :: 11
ATTR_COOL_OK     :: 12

TAG_PROD   :: u32(0x01)
TAG_CRIT   :: u32(0x02)
TAG_EDGE   :: u32(0x04)
TAG_AUTO   :: u32(0x08)

add_alpha :: proc "contextless" (vm: ^ReteVM, attr: i32, op: AlphaTestOp, arg1: i32, arg2: i32, tag_mask: u32) -> u16 {
	idx := vm.num_alphas
	vm.num_alphas += 1
	vm.alphas[idx] = AlphaNode{
		attr_expected = attr,
		op            = op,
		arg1          = arg1,
		arg2          = arg2,
		tag_mask      = tag_mask,
	}
	return u16(idx)
}

add_beta :: proc "contextless" (
	vm: ^ReteVM,
	is_root_left: bool,
	left_id: u16,
	right_alpha: u16,
	lf: JoinField,
	rf: JoinField,
	terminal_rule: i16,
) -> u16 {
	idx := vm.num_betas
	vm.num_betas += 1
	vm.betas[idx] = BetaNode{
		id             = u16(idx),
		is_root_left   = is_root_left,
		left_id        = left_id,
		right_alpha_id = right_alpha,
		left_field     = lf,
		right_field    = rf,
		terminal_rule  = terminal_rule,
		child_beta_0   = -1,
		child_beta_1   = -1,
	}
	if !is_root_left {
		parent := &vm.betas[left_id]
		if parent.child_beta_0 < 0 {
			parent.child_beta_0 = i16(idx)
		} else {
			parent.child_beta_1 = i16(idx)
		}
	}
	return u16(idx)
}

add_rule :: proc "contextless" (vm: ^ReteVM, salience: i32, spec: u32, limit: u32, acts: []RuleAction) -> i16 {
	rid := vm.num_rules
	vm.num_rules += 1
	start := vm.num_actions
	for a in acts {
		vm.actions[vm.num_actions] = a
		vm.num_actions += 1
	}
	vm.rules[rid] = RuleDef{
		id           = u16(rid),
		salience     = salience,
		specificity  = spec,
		action_start = u16(start),
		action_len   = u16(len(acts)),
		fire_limit   = limit,
	}
	return i16(rid)
}

compile_rulebase :: proc "contextless" (vm: ^ReteVM) {
	// Alpha nodes (0..15)
	a_hot_cpu    := add_alpha(vm, ATTR_CPU_TEMP, .GT, 82, 0, TAG_PROD)        // 0
	a_high_load  := add_alpha(vm, ATTR_CPU_LOAD, .GE, 75, 0, TAG_PROD)        // 1
	a_net_loss   := add_alpha(vm, ATTR_NET_LOSS, .RANGE, 15, 100, 0)          // 2
	a_link_flap  := add_alpha(vm, ATTR_LINK_FLAP, .GT, 3, 0, TAG_EDGE)        // 3
	a_power_spk  := add_alpha(vm, ATTR_POWER_DRAW, .GT, 450, 0, TAG_CRIT)     // 4
	a_auth_fail  := add_alpha(vm, ATTR_AUTH_FAIL, .GE, 5, 0, 0)               // 5
	a_geo_risk   := add_alpha(vm, ATTR_GEO_RISK, .GT, 60, 0, TAG_EDGE)        // 6
	a_therm_alt  := add_alpha(vm, ATTR_THERM_ALERT, .GT, 0, 0, TAG_AUTO)      // 7
	a_cool_ok    := add_alpha(vm, ATTR_COOL_OK, .EQ, 1, 0, 0)                 // 8
	a_drain_rt   := add_alpha(vm, ATTR_DRAIN_ROUTE, .NEQ, 0, 0, TAG_AUTO)     // 9
	a_crit_mask  := add_alpha(vm, ATTR_CPU_TEMP, .MASK_ALL, 0, 0, TAG_PROD | TAG_CRIT) // 10
	a_any_auto   := add_alpha(vm, ATTR_SHED_LOAD, .MASK_ANY, 0, 0, TAG_AUTO | TAG_CRIT) // 11

	// Rules (0..5)
	r_therm := add_rule(vm, 90, 2, 64, []RuleAction{
		{op = .ASSERT_DERIVED, attr = ATTR_THERM_ALERT, val = 10, tag_bits = TAG_AUTO | TAG_CRIT},
		{op = .ACCUM_SCORE, val = 50},
	})
	r_shed := add_rule(vm, 120, 3, 64, []RuleAction{
		{op = .ASSERT_DERIVED, attr = ATTR_SHED_LOAD, val = 25, tag_bits = TAG_AUTO | TAG_CRIT},
		{op = .RETRACT_RIGHT},
		{op = .ACCUM_SCORE, val = 120},
	})
	r_drain := add_rule(vm, 80, 2, 64, []RuleAction{
		{op = .ASSERT_DERIVED, attr = ATTR_DRAIN_ROUTE, val = 5, tag_bits = TAG_AUTO},
		{op = .ACCUM_SCORE, val = 40},
	})
	r_lock := add_rule(vm, 110, 2, 64, []RuleAction{
		{op = .ASSERT_DERIVED, attr = ATTR_LOCK_ACCT, val = 1, tag_bits = TAG_AUTO | TAG_CRIT},
		{op = .RETRACT_PARENT},
		{op = .ACCUM_SCORE, val = 95},
	})
	r_hysteresis := add_rule(vm, 150, 2, 64, []RuleAction{
		{op = .RETRACT_PARENT},
		{op = .RETRACT_RIGHT},
		{op = .ACCUM_SCORE, val = 30},
	})
	r_casc_drain := add_rule(vm, 100, 3, 64, []RuleAction{
		{op = .ACCUM_SCORE, val = 77},
		{op = .RETRACT_RIGHT},
	})

	// Beta join tree
	// b0: hot_cpu(entity) JOIN high_load(entity) -> r_therm
	b0 := add_beta(vm, true, a_hot_cpu, a_high_load, .ENTITY, .ENTITY, r_therm)
	// b1: b0(entity) JOIN power_spike(entity) -> r_shed (3-way cascade)
	_ = add_beta(vm, false, b0, a_power_spk, .ENTITY, .ENTITY, r_shed)
	// b2: net_loss(entity) JOIN link_flap(entity) -> r_drain
	b2 := add_beta(vm, true, a_net_loss, a_link_flap, .ENTITY, .ENTITY, r_drain)
	// b3: b2(entity) JOIN therm_alert(entity) -> r_casc_drain (multi-alert correlation)
	_ = add_beta(vm, false, b2, a_therm_alt, .ENTITY, .ENTITY, r_casc_drain)
	// b4: auth_fail(entity) JOIN geo_risk(entity) -> r_lock
	_ = add_beta(vm, true, a_auth_fail, a_geo_risk, .ENTITY, .ENTITY, r_lock)
	// b5: therm_alert(entity) JOIN cool_ok(entity) -> r_hysteresis
	_ = add_beta(vm, true, a_therm_alt, a_cool_ok, .ENTITY, .ENTITY, r_hysteresis)
	// b6: crit_mask(entity) JOIN any_auto(entity) -> r_casc_drain
	_ = add_beta(vm, true, a_crit_mask, a_any_auto, .ENTITY, .ENTITY, r_casc_drain)
	// b7: drain_rt(entity) JOIN cool_ok(entity) -> r_hysteresis
	_ = add_beta(vm, true, a_drain_rt, a_cool_ok, .ENTITY, .ENTITY, r_hysteresis)
}
