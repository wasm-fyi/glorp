(module
  ;; Wasm 3.0 multi-memory + extended-const + branch-hinting GATv2 embedding checkpoint
  (import "env" "memory" (memory $m0 1))
  (memory $emb_mem 16)

  ;; Extended-const stride = 256 bytes (64 floats * 4)
  (global $EMB_STRIDE i32 (i32.mul (i32.const 64) (i32.const 4)))
  (global $EMB_LIMIT i32 (i32.mul (i32.const 16) (i32.const 65536)))

  (func (export "gat_mm_reset")
    (memory.fill $emb_mem (i32.const 0) (i32.const 0) (i32.const 262144))
  )

  (func (export "gat_mm_store_emb") (param $node i32) (param $src_ptr i32) (param $nbytes i32)
    (local $dst i32)
    (local.set $dst (i32.mul (local.get $node) (global.get $EMB_STRIDE)))
    (i32.le_u (i32.add (local.get $dst) (local.get $nbytes)) (global.get $EMB_LIMIT))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (memory.copy $emb_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
      )
    )
  )

  (func (export "gat_mm_load_emb") (param $node i32) (param $dst_ptr i32) (param $nbytes i32)
    (local $src i32)
    (local.set $src (i32.mul (local.get $node) (global.get $EMB_STRIDE)))
    (i32.le_u (i32.add (local.get $src) (local.get $nbytes)) (global.get $EMB_LIMIT))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (memory.copy $m0 $emb_mem (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
      )
    )
  )

  (func (export "gat_mm_checksum_and_hint") (param $ptr i32) (param $n i32) (result i64)
    (local $i i32)
    (local $p i32)
    (local $v f32)
    (local $acc i64)
    (local.set $i (i32.const 0))
    (local.set $p (local.get $ptr))
    (local.set $acc (i64.const 14695981039346656037))
    (block $done
      (loop $lp
        (local.set $v (f32.load $m0 (local.get $p)))
        ;; Branch-hinted hot finite non-negative attention weight path
        (f32.ge (local.get $v) (f32.const 0.0))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $acc
              (i64.mul
                (i64.xor (local.get $acc) (i64.trunc_sat_f32_s (f32.mul (local.get $v) (f32.const 100000.0))))
                (i64.const 1099511628211)))
          )
        )
        (local.set $p (i32.add (local.get $p) (i32.const 4)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (local.get $n))
        (@metadata.code.branch_hint "\01")
        (br_if $lp)
      )
    )
    (local.get $acc)
  )
)
