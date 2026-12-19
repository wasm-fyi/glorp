(module
  ;; Wasm 3.0 Exception Tags for high-dimensional k-NN query validation
  (tag $tag_dim_mismatch (param i32 i32))  ;; (actual_dim, expected_dim)
  (tag $tag_invalid_k    (param i32 i32))  ;; (k, max_n)
  (tag $tag_non_finite   (param f64))      ;; (bad_coord)

  (func $validate_query_inner
    (param $dim i32) (param $exp_dim i32) (param $k i32) (param $n i32) (param $probe f64)
    (result i32)
    (if (i32.ne (local.get $dim) (local.get $exp_dim))
      (then (throw $tag_dim_mismatch (local.get $dim) (local.get $exp_dim)))
    )
    (if (i32.or (i32.le_s (local.get $k) (i32.const 0)) (i32.gt_s (local.get $k) (local.get $n)))
      (then (throw $tag_invalid_k (local.get $k) (local.get $n)))
    )
    ;; Reject NaN or huge overflowed coordinates (|probe| > 1e12 or probe != probe)
    (if (i32.or (f64.ne (local.get $probe) (local.get $probe))
                (f64.gt (f64.abs (local.get $probe)) (f64.const 1.0e12)))
      (then (throw $tag_non_finite (local.get $probe)))
    )
    (i32.const 1)
  )

  ;; Guarded validator using Wasm 3.0 try_table + catch
  ;; Returns 1 if valid, or negative diagnostic code if an exception was caught
  (func (export "ball_exn_validate_query")
    (param $dim i32) (param $exp_dim i32) (param $k i32) (param $n i32) (param $probe f64)
    (result i32)
    (local $a i32)
    (local $b i32)
    (local $v f64)

    (block $on_nonfinite (result f64)
      (block $on_bad_k (result i32 i32)
        (block $on_dim (result i32 i32)
          (try_table
            (catch $tag_dim_mismatch $on_dim)
            (catch $tag_invalid_k $on_bad_k)
            (catch $tag_non_finite $on_nonfinite)
            (return
              (call $validate_query_inner
                (local.get $dim)
                (local.get $exp_dim)
                (local.get $k)
                (local.get $n)
                (local.get $probe)))
          )
        )
        (local.set $b) (local.set $a)
        (return (i32.sub (i32.const -100) (i32.xor (local.get $a) (local.get $b))))
      )
      (local.set $b) (local.set $a)
      (return (i32.sub (i32.const -200) (i32.add (local.get $a) (local.get $b))))
    )
    (local.set $v)
    (i32.const -300)
  )
)
