(module
  (import "env" "memory" (memory $mem0 1))
  ;; Auxiliary memory 1 stores backup band strips and pivot multipliers
  (memory $aux_mem 4)

  (tag $exn_zero_pivot (param i32 i32)) ;; (row, stage)
  (global $fault_digest (mut i32) (i32.const 0x811c9dc5))

  (func (export "penta_aux_reset")
    (memory.fill $aux_mem (i32.const 0) (i32.const 0) (i32.const 65536))
    (global.set $fault_digest (i32.const 0x811c9dc5))
  )

  ;; Copy bytes from $mem0[src] -> $aux_mem[aux_off]
  (func (export "penta_aux_store_strip") (param $src i32) (param $aux_off i32) (param $nbytes i32)
    (memory.copy $aux_mem $mem0 (local.get $aux_off) (local.get $src) (local.get $nbytes))
  )

  ;; Copy bytes from $aux_mem[aux_off] -> $mem0[dst]
  (func (export "penta_aux_load_strip") (param $aux_off i32) (param $dst i32) (param $nbytes i32)
    (memory.copy $mem0 $aux_mem (local.get $dst) (local.get $aux_off) (local.get $nbytes))
  )

  (func $assert_nonzero_pivot (param $piv f64) (param $row i32) (param $stage i32)
    (if (f64.lt (f64.abs (local.get $piv)) (f64.const 1e-11))
      (then
        (throw $exn_zero_pivot (local.get $row) (local.get $stage))
      )
    )
  )

  ;; Returns 0 if pivot is healthy, -1 if caught degenerate pivot via Wasm 3.0 try_table/catch_ref/throw_ref
  (func (export "penta_check_pivot_exn") (param $piv f64) (param $row i32) (param $stage i32) (result i32)
    (local $r i32)
    (local $s i32)
    (local $ex exnref)
    (block $on_fault (result i32 i32)
      (try_table (catch $exn_zero_pivot $on_fault)
        (block $rethrow (result i32 i32 exnref)
          (try_table (catch_ref $exn_zero_pivot $rethrow)
            (call $assert_nonzero_pivot (local.get $piv) (local.get $row) (local.get $stage))
            (return (i32.const 0))
          )
          (return (i32.const 0))
        )
        (local.set $ex)
        (local.set $s)
        (local.set $r)
        (throw_ref (local.get $ex))
      )
      (return (i32.const 0))
    )
    (local.set $s)
    (local.set $r)
    (global.set $fault_digest
      (i32.mul
        (i32.xor (global.get $fault_digest) (i32.xor (i32.shl (local.get $r) (i32.const 4)) (local.get $s)))
        (i32.const 16777619)))
    (i32.const -1)
  )

  (func (export "penta_aux_fault_digest") (result i32)
    (global.get $fault_digest)
  )
)
