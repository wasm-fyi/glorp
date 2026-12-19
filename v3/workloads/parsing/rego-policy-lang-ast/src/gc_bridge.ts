// @ts-ignore: decorator
@external("rego_gc", "gc_ast_reset")
export declare function gc_ast_reset(): void;

// @ts-ignore: decorator
@external("rego_gc", "gc_new_term")
export declare function gc_new_term(kind: i32, hash: u64, a_id: i32, b_id: i32): i32;

// @ts-ignore: decorator
@external("rego_gc", "gc_term_attach_elems")
export declare function gc_term_attach_elems(tid: i32, start: i32, count: i32): void;

// @ts-ignore: decorator
@external("rego_gc", "gc_term_attach_comp_body")
export declare function gc_term_attach_comp_body(tid: i32, estart: i32, ecount: i32): void;

// @ts-ignore: decorator
@external("rego_gc", "gc_new_expr")
export declare function gc_new_expr(
  idx: i32,
  neg: i32,
  op_kind: i32,
  lhs_id: i32,
  rhs_id: i32,
  unify_kind: i32,
  ukey_id: i32,
  uval_id: i32,
  ucoll_id: i32,
  eb_start: i32,
  eb_count: i32
): i32;

// @ts-ignore: decorator
@external("rego_gc", "gc_new_rule")
export declare function gc_new_rule(
  name_hash: u64,
  flags: i32,
  hk_id: i32,
  hv_id: i32,
  body_start: i32,
  body_count: i32
): i32;

// @ts-ignore: decorator
@external("rego_gc", "gc_finalize_module")
export declare function gc_finalize_module(pkg_hash: u64, imports_count: i32): void;

// @ts-ignore: decorator
@external("rego_gc", "gc_analyze_module")
export declare function gc_analyze_module(): u64;
