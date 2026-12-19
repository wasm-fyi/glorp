(module
  ;; Wasm 3.0 tail-call + multivalue transition selector for MACSE triple-phase codon DP
  (type $trans_fn (func (param i32 i32 i32 i32) (result i32 i32)))

  (table $trans_tbl 3 (ref null $trans_fn))

  ;; Mode 0: Complete 3-nt codon transition (returns score, state_tag=0)
  (func $step_codon (type $trans_fn) (param $prev i32) (param $emit i32) (param $syn_bonus i32) (param $pen i32) (result i32 i32)
    (i32.add (local.get $prev) (i32.add (local.get $emit) (local.get $syn_bonus)))
    (i32.const 0)
  )

  ;; Mode 1: 1bp frameshift indel transition (returns penalized score, state_tag=1)
  (func $step_fs1 (type $trans_fn) (param $prev i32) (param $emit i32) (param $syn_bonus i32) (param $pen i32) (result i32 i32)
    (i32.sub (i32.add (local.get $prev) (local.get $emit)) (local.get $pen))
    (i32.const 1)
  )

  ;; Mode 2: 2bp frameshift indel transition (returns penalized score, state_tag=2)
  (func $step_fs2 (type $trans_fn) (param $prev i32) (param $emit i32) (param $syn_bonus i32) (param $pen i32) (result i32 i32)
    (i32.sub (i32.add (local.get $prev) (local.get $emit)) (i32.add (local.get $pen) (i32.const 8)))
    (i32.const 2)
  )

  (elem (table $trans_tbl) (i32.const 0) (ref $trans_fn)
    (ref.func $step_codon)
    (ref.func $step_fs1)
    (ref.func $step_fs2)
  )

  (func $dispatch_step (param $mode i32) (param $prev i32) (param $emit i32) (param $syn i32) (param $pen i32) (result i32 i32)
    (return_call_indirect (type $trans_fn)
      (local.get $prev) (local.get $emit) (local.get $syn) (local.get $pen)
      (i32.rem_u (local.get $mode) (i32.const 3))
    )
  )

  ;; Compare two transitions using multivalue tail-call dispatch and return packed (score << 2 | tag)
  (func (export "macse_eval_transition") (param $mode i32) (param $prev i32) (param $emit i32) (param $syn i32) (param $pen i32) (result i32)
    (local $sc i32)
    (local $tag i32)
    (call $dispatch_step (local.get $mode) (local.get $prev) (local.get $emit) (local.get $syn) (local.get $pen))
    (local.set $tag)
    (local.set $sc)
    (i32.or (i32.shl (local.get $sc) (i32.const 2)) (i32.and (local.get $tag) (i32.const 3)))
  )
)
