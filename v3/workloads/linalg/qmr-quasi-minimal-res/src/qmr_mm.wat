(module
  (import "env" "memory" (memory $mem0 1))
  ;; Auxiliary memory 1 ($krylov_mem): 512 KiB for Bi-Lanczos look-ahead block basis and residual checkpoints
  (memory $krylov_mem 8)

  (func (export "qmr_aux_reset")
    (memory.fill $krylov_mem (i32.const 0) (i32.const 0) (i32.const 65536))
  )

  ;; Copy Krylov vector from $mem0[src] -> $krylov_mem[aux_off]
  (func (export "qmr_aux_save_vec") (param $src i32) (param $aux_off i32) (param $nbytes i32)
    (memory.copy $krylov_mem $mem0 (local.get $aux_off) (local.get $src) (local.get $nbytes))
  )

  ;; Restore Krylov vector from $krylov_mem[aux_off] -> $mem0[dst]
  (func (export "qmr_aux_load_vec") (param $aux_off i32) (param $dst i32) (param $nbytes i32)
    (memory.copy $mem0 $krylov_mem (local.get $dst) (local.get $aux_off) (local.get $nbytes))
  )

  ;; Compute squared L2 norm of an f64 vector stored directly in $krylov_mem
  (func (export "qmr_aux_norm2_f64") (param $aux_off i32) (param $count i32) (result f64)
    (local $i i32)
    (local $acc f64)
    (local $v f64)
    (local.set $acc (f64.const 0.0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $v (f64.load $krylov_mem (i32.add (local.get $aux_off) (i32.shl (local.get $i) (i32.const 3)))))
        (local.set $acc (f64.add (local.get $acc) (f64.mul (local.get $v) (local.get $v))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
