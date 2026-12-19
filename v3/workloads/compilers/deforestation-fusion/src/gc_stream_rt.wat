(module
  (import "main" "memory" (memory $m0 1))

  ;; WasmGC cons-list hierarchy for unfused reference vs zero-allocation fused stream
  (rec
    (type $list_base (sub (struct (field $tag i32))))
    (type $nil (sub final $list_base (struct (field $tag i32))))
    (type $cons (sub final $list_base (struct
      (field $tag i32)
      (field $head i32)
      (field $tail (ref null $list_base))
    )))
    (type $xform_fn (func (param i32 i32 i32) (result i32)))
    (type $fold_fn (func (param i32 i32) (result i32)))
  )

  (table $k_tbl 4 (ref null $xform_fn))

  ;; Kernel 0: x * a + b
  (func $k_mul_add (type $xform_fn) (param $x i32) (param $a i32) (param $b i32) (result i32)
    (i32.add (i32.mul (local.get $x) (local.get $a)) (local.get $b))
  )
  ;; Kernel 1: (x ^ a) + (x >> 1)
  (func $k_xor_shift (type $xform_fn) (param $x i32) (param $a i32) (param $b i32) (result i32)
    (i32.add (i32.xor (local.get $x) (local.get $a)) (i32.shr_s (local.get $x) (i32.const 1)))
  )
  ;; Kernel 2: (x * x + a) & 0xffff
  (func $k_sq_mod (type $xform_fn) (param $x i32) (param $a i32) (param $b i32) (result i32)
    (i32.and (i32.add (i32.mul (local.get $x) (local.get $x)) (local.get $a)) (i32.const 0xffff))
  )
  ;; Kernel 3: predicate (x % a) != 0  (returns 1 or 0)
  (func $k_pred_mod (type $xform_fn) (param $x i32) (param $a i32) (param $b i32) (result i32)
    (i32.ne (i32.rem_s (local.get $x) (local.get $a)) (i32.const 0))
  )

  (elem (table $k_tbl) (i32.const 0) (ref $xform_fn)
    (ref.func $k_mul_add)
    (ref.func $k_xor_shift)
    (ref.func $k_sq_mod)
    (ref.func $k_pred_mod)
  )

  (func $fold_step (type $fold_fn) (param $acc i32) (param $x i32) (result i32)
    (i32.add (i32.mul (local.get $acc) (i32.const 131)) (local.get $x))
  )
  (elem declare func $fold_step)

  ;; Build an unfused WasmGC cons list for [lo..hi] (used on bounded check to verify fusion equivalence)
  (func $build_gc_list (param $lo i32) (param $hi i32) (result (ref null $list_base))
    (local $cur (ref null $list_base))
    (local $v i32)
    (local.set $cur (struct.new $nil (i32.const 0)))
    (local.set $v (local.get $hi))
    (loop $L
      (if (i32.ge_s (local.get $v) (local.get $lo))
        (then
          (local.set $cur (struct.new $cons (i32.const 1) (local.get $v) (local.get $cur)))
          (local.set $v (i32.sub (local.get $v) (i32.const 1)))
          (br $L)
        )
      )
    )
    (local.get $cur)
  )

  ;; Unfused foldr over WasmGC cons cells using br_on_cast + call_ref
  (func $eval_unfused_list
    (param $head (ref null $list_base))
    (param $stages_ptr i32) (param $stage_off i32) (param $n_stages i32)
    (param $init i32)
    (result i32)
    (local $cur (ref null $list_base))
    (local $c (ref $cons))
    (local $acc i32)
    (local $taken i32)
    (local $x i32)
    (local $s i32)
    (local $sptr i32)
    (local $skind i32)
    (local $kslot i32)
    (local $a0 i32)
    (local $a1 i32)
    (local $keep i32)
    (local $fn (ref $xform_fn))
    (local $ffn (ref $fold_fn))

    (local.set $cur (local.get $head))
    (local.set $acc (local.get $init))
    (local.set $ffn (ref.func $fold_step))

    (block $done
      (loop $walk
        (if (ref.is_null (local.get $cur)) (then (br $done)))
        (block $is_cons (result (ref $cons))
          (drop (br_on_cast $is_cons (ref $list_base) (ref $cons) (ref.as_non_null (local.get $cur))))
          (br $done)
        )
        (local.set $c)
        (local.set $x (struct.get $cons $head (local.get $c)))
        (local.set $cur (struct.get $cons $tail (local.get $c)))

        (local.set $s (i32.const 0))
        (local.set $keep (i32.const 1))
        (block $drop_elem
          (loop $st
            (if (i32.lt_u (local.get $s) (local.get $n_stages))
              (then
                (local.set $sptr (i32.add (local.get $stages_ptr) (i32.shl (i32.add (local.get $stage_off) (local.get $s)) (i32.const 4))))
                (local.set $skind (i32.load (local.get $sptr)))
                (local.set $kslot (i32.load (i32.add (local.get $sptr) (i32.const 4))))
                (local.set $a0 (i32.load (i32.add (local.get $sptr) (i32.const 8))))
                (local.set $a1 (i32.load (i32.add (local.get $sptr) (i32.const 12))))

                (if (i32.eq (local.get $skind) (i32.const 1))
                  (then
                    (local.set $fn (ref.as_non_null (table.get $k_tbl (i32.and (local.get $kslot) (i32.const 3)))))
                    (local.set $x (call_ref $xform_fn (local.get $x) (local.get $a0) (local.get $a1) (local.get $fn)))
                  )
                )
                (if (i32.eq (local.get $skind) (i32.const 2))
                  (then
                    (local.set $fn (ref.as_non_null (table.get $k_tbl (i32.const 3))))
                    (if (i32.eqz (call_ref $xform_fn (local.get $x) (local.get $a0) (local.get $a1) (local.get $fn)))
                      (then
                        (local.set $keep (i32.const 0))
                        (br $drop_elem)
                      )
                    )
                  )
                )
                (if (i32.eq (local.get $skind) (i32.const 3))
                  (then
                    (if (i32.ge_s (local.get $taken) (local.get $a0))
                      (then (br $done))
                    )
                    (local.set $taken (i32.add (local.get $taken) (i32.const 1)))
                  )
                )
                (local.set $s (i32.add (local.get $s) (i32.const 1)))
                (br $st)
              )
            )
          )
        )
        (if (local.get $keep)
          (then
            (local.set $acc (call_ref $fold_fn (local.get $acc) (local.get $x) (local.get $ffn)))
          )
        )
        (br $walk)
      )
    )
    (local.get $acc)
  )

  ;; Deforested fused execution: zero intermediate WasmGC cons allocations!
  (func $eval_fused_stream
    (param $lo i32) (param $hi i32)
    (param $stages_ptr i32) (param $stage_off i32) (param $n_stages i32)
    (param $init i32)
    (result i32)
    (local $v i32)
    (local $acc i32)
    (local $taken i32)
    (local $x i32)
    (local $s i32)
    (local $sptr i32)
    (local $skind i32)
    (local $kslot i32)
    (local $a0 i32)
    (local $a1 i32)
    (local $keep i32)
    (local $fn (ref $xform_fn))
    (local $ffn (ref $fold_fn))

    (local.set $v (local.get $lo))
    (local.set $acc (local.get $init))
    (local.set $ffn (ref.func $fold_step))

    (block $done
      (loop $gen
        (if (i32.gt_s (local.get $v) (local.get $hi)) (then (br $done)))
        (local.set $x (local.get $v))
        (local.set $v (i32.add (local.get $v) (i32.const 1)))

        (local.set $s (i32.const 0))
        (local.set $keep (i32.const 1))
        (block $drop_elem
          (loop $st
            (if (i32.lt_u (local.get $s) (local.get $n_stages))
              (then
                (local.set $sptr (i32.add (local.get $stages_ptr) (i32.shl (i32.add (local.get $stage_off) (local.get $s)) (i32.const 4))))
                (local.set $skind (i32.load (local.get $sptr)))
                (local.set $kslot (i32.load (i32.add (local.get $sptr) (i32.const 4))))
                (local.set $a0 (i32.load (i32.add (local.get $sptr) (i32.const 8))))
                (local.set $a1 (i32.load (i32.add (local.get $sptr) (i32.const 12))))

                (if (i32.eq (local.get $skind) (i32.const 1))
                  (then
                    (local.set $fn (ref.as_non_null (table.get $k_tbl (i32.and (local.get $kslot) (i32.const 3)))))
                    (local.set $x (call_ref $xform_fn (local.get $x) (local.get $a0) (local.get $a1) (local.get $fn)))
                  )
                )
                (if (i32.eq (local.get $skind) (i32.const 2))
                  (then
                    (local.set $fn (ref.as_non_null (table.get $k_tbl (i32.const 3))))
                    (if (i32.eqz (call_ref $xform_fn (local.get $x) (local.get $a0) (local.get $a1) (local.get $fn)))
                      (then
                        (local.set $keep (i32.const 0))
                        (br $drop_elem)
                      )
                    )
                  )
                )
                (if (i32.eq (local.get $skind) (i32.const 3))
                  (then
                    (if (i32.ge_s (local.get $taken) (local.get $a0))
                      (then (br $done))
                    )
                    (local.set $taken (i32.add (local.get $taken) (i32.const 1)))
                  )
                )
                (local.set $s (i32.add (local.get $s) (i32.const 1)))
                (br $st)
              )
            )
          )
        )
        (if (local.get $keep)
          (then
            (local.set $acc (call_ref $fold_fn (local.get $acc) (local.get $x) (local.get $ffn)))
          )
        )
        (br $gen)
      )
    )
    (local.get $acc)
  )

  (func (export "run_fused_and_check")
    (param $pipes_ptr i32) (param $n_pipes i32) (param $stages_ptr i32)
    (result i64)
    (local $i i32)
    (local $pptr i32)
    (local $lo i32)
    (local $hi i32)
    (local $soff i32)
    (local $nst i32)
    (local $init i32)
    (local $fused i32)
    (local $unfused i32)
    (local $acc i64)
    (local $matches i32)

    (local.set $acc (i64.const 0x811c9dc5))
    (loop $L
      (if (i32.lt_u (local.get $i) (local.get $n_pipes))
        (then
          ;; FlatPipelineDesc is 24 bytes
          (local.set $pptr (i32.add (local.get $pipes_ptr) (i32.mul (local.get $i) (i32.const 24))))
          (local.set $lo (i32.load (local.get $pptr)))
          (local.set $hi (i32.load (i32.add (local.get $pptr) (i32.const 4))))
          (local.set $soff (i32.load (i32.add (local.get $pptr) (i32.const 8))))
          (local.set $nst (i32.load (i32.add (local.get $pptr) (i32.const 12))))
          (local.set $init (i32.load (i32.add (local.get $pptr) (i32.const 16))))

          (local.set $fused
            (call $eval_fused_stream (local.get $lo) (local.get $hi)
              (local.get $stages_ptr) (local.get $soff) (local.get $nst) (local.get $init))
          )
          (local.set $unfused
            (call $eval_unfused_list
              (call $build_gc_list (local.get $lo) (local.get $hi))
              (local.get $stages_ptr) (local.get $soff) (local.get $nst) (local.get $init))
          )
          (if (i32.eq (local.get $fused) (local.get $unfused))
            (then (local.set $matches (i32.add (local.get $matches) (i32.const 1))))
          )
          (local.set $acc
            (i64.mul
              (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $fused)))
              (i64.const 1099511628211)
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L)
        )
      )
    )
    (i64.xor (local.get $acc) (i64.shl (i64.extend_i32_u (local.get $matches)) (i64.const 48)))
  )
)
