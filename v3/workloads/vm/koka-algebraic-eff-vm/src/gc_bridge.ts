@external("env", "eff_gc_reset")
export declare function effGcReset(): void;

@external("env", "eff_ev_push")
export declare function effEvPush(effTag: i32, markerId: i32, tailRes: i32, initState: i32): i32;

@external("env", "eff_ev_pop")
export declare function effEvPop(): i32;

@external("env", "eff_ev_lookup_state")
export declare function effEvLookupState(effTag: i32): i32;

@external("env", "eff_ev_perform")
export declare function effEvPerform(effTag: i32, op: i32, arg: i32): i64;

@external("env", "eff_cont_capture")
export declare function effContCapture(
  pc: i32, sp: i32, fp: i32, markerId: i32,
  r0: i32, r1: i32, r2: i32, r3: i32
): i32;

@external("env", "eff_cont_clone")
export declare function effContClone(cid: i32): i32;

@external("env", "eff_cont_restore_ev")
export declare function effContRestoreEv(cid: i32): i32;

@external("env", "eff_cont_get")
export declare function effContGet(cid: i32, which: i32): i32;

@external("env", "eff_get_stat")
export declare function effGetStat(which: i32): i32;
