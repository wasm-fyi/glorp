fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn verify_ltl_case(
  model : KripkeModel,
  formula : Ltl,
  expected_holds : Bool,
  h : UInt64,
) -> (UInt64, Bool) {
  let res = check_ltl_ndfs(model, formula)
  if res.holds != expected_holds || !res.lasso_verified {
    return (h, false)
  }
  let mut acc = fnv1a_u64(h, if res.holds { 1UL } else { 0UL })
  acc = fnv1a_u64(acc, res.blue_visited.to_uint64())
  acc = fnv1a_u64(acc, res.red_visited.to_uint64())
  acc = fnv1a_u64(acc, res.lasso_stem_len.to_uint64())
  acc = fnv1a_u64(acc, res.lasso_cycle_len.to_uint64())
  (acc, true)
}

fn verify_ctl_case(
  model : KripkeModel,
  formula : Ctl,
  expected_holds : Bool,
  h : UInt64,
) -> (UInt64, Bool) {
  let (holds, cnt) = check_ctl(model, formula)
  if holds != expected_holds {
    return (h, false)
  }
  let mut acc = fnv1a_u64(h, if holds { 1UL } else { 0UL })
  acc = fnv1a_u64(acc, cnt.to_uint64())
  (acc, true)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let peterson = build_peterson_model(true)
  let buggy = build_buggy_mutex_model()
  let abp = build_abp_model()
  let prodcons = build_prodcons_model()

  h = fnv1a_u64(h, peterson.num_states.to_uint64())
  h = fnv1a_u64(h, buggy.num_states.to_uint64())
  h = fnv1a_u64(h, abp.num_states.to_uint64())
  h = fnv1a_u64(h, prodcons.num_states.to_uint64())

  // 1. Peterson safety: G !(crit0 & crit1) -> MUST HOLD
  let p_crit0 = LProp(0)
  let p_crit1 = LProp(1)
  let p_req0 = LProp(2)
  let p_req1 = LProp(3)
  let p_fair0 = LProp(4)
  let p_fair1 = LProp(5)
  let p_deliv = LProp(6)
  let p_err = LProp(7)

  let (h1, ok1) = verify_ltl_case(
    peterson,
    LGlobally(LNot(LAnd(p_crit0, p_crit1))),
    true,
    h,
  )
  if !ok1 { panic() }
  h = h1

  // 2. Peterson CTL safety AG !(crit0 & crit1) -> MUST HOLD
  let (h2, ok2) = verify_ctl_case(
    peterson,
    CAG(CNot(CAnd(CProp(0), CProp(1)))),
    true,
    h,
  )
  if !ok2 { panic() }
  h = h2

  // 3. Peterson reachability EF (crit0) and AX (!crit0) -> MUST HOLD
  let (h3, ok3) = verify_ctl_case(
    peterson,
    CAnd(CEF(CProp(0)), CAX(CNot(COr(CProp(0), CFalse)))),
    true,
    h,
  )
  if !ok3 { panic() }
  h = h3

  // 4. Peterson response without fairness: G(req0 -> F crit0) -> FAILS (adversarial scheduler starves p0)
  let (h4, ok4) = verify_ltl_case(
    peterson,
    LGlobally(ltl_implies(p_req0, LEventually(p_crit0))),
    false,
    h,
  )
  if !ok4 { panic() }
  h = h4

  // 5. Peterson response WITH weak fairness on both processes: (GF fair0 & GF fair1) -> G(req0 -> F crit0)
  let fair_liveness = ltl_implies(
    LAnd(LGlobally(LEventually(p_fair0)), LGlobally(LEventually(p_fair1))),
    LGlobally(ltl_implies(p_req0, LEventually(p_crit0))),
  )
  let (h5, ok5) = verify_ltl_case(peterson, fair_liveness, true, h)
  if !ok5 { panic() }
  h = h5

  // 6. Buggy mutex safety: G !(crit0 & crit1) -> FAILS with verified counterexample lasso!
  let (h6, ok6) = verify_ltl_case(
    buggy,
    LGlobally(LNot(LAnd(p_crit0, p_crit1))),
    false,
    h,
  )
  if !ok6 { panic() }
  h = h6

  // 7. Buggy mutex CTL: AG !(crit0 & crit1) -> FAILS
  let (h7, ok7) = verify_ctl_case(
    buggy,
    CAG(CNot(CAnd(CProp(0), CProp(1)))),
    false,
    h,
  )
  if !ok7 { panic() }
  h = h7

  // 8. Alternating Bit Protocol safety: G !error_flag (no spurious delivery when idle) -> MUST HOLD
  let (h8, ok8) = verify_ltl_case(abp, LGlobally(LNot(p_err)), true, h)
  if !ok8 { panic() }
  h = h8

  // 9. ABP reachability of delivery: CTL EF delivered -> MUST HOLD; LTL G(!delivered) -> FAILS
  let (h9, ok9) = verify_ctl_case(abp, CEF(CProp(6)), true, h)
  if !ok9 { panic() }
  h = h9

  let (h10, ok10) = verify_ltl_case(abp, LGlobally(LNot(p_deliv)), false, h)
  if !ok10 { panic() }
  h = h10

  // 10. Producer-Consumer safety: G !(crit0 & crit1) & G !overflow -> MUST HOLD
  let (h11, ok11) = verify_ltl_case(
    prodcons,
    LAnd(LGlobally(LNot(LAnd(p_crit0, p_crit1))), LGlobally(LNot(p_err))),
    true,
    h,
  )
  if !ok11 { panic() }
  h = h11

  // 11. Producer-Consumer CTL: AG (req0 -> EF crit0) & EF (full) & AF crit0 & A[!crit1 U crit0] -> MUST HOLD
  let (h12, ok12) = verify_ctl_case(
    prodcons,
    CAnd(
      CAnd(CAG(COr(CNot(CProp(2)), CEF(CProp(0)))), CEF(CProp(6))),
      CAnd(CAF(CProp(0)), CAU(CNot(CProp(1)), CProp(0))),
    ),
    true,
    h,
  )
  if !ok12 { panic() }
  h = h12

  // 12. Producer-Consumer bounded-progress liveness: G(req1 -> F crit1) -> MUST HOLD
  let (h13, ok13) = verify_ltl_case(
    prodcons,
    LGlobally(ltl_implies(p_req1, LEventually(p_crit1))),
    true,
    h,
  )
  if !ok13 { panic() }
  h = h13

  // 13. Peterson process 1 starvation without fairness: G(req1 -> F crit1) -> FAILS
  let (h14, ok14) = verify_ltl_case(
    peterson,
    LGlobally(ltl_implies(p_req1, LEventually(p_crit1))),
    false,
    h,
  )
  if !ok14 { panic() }
  h = h14

  h
}
