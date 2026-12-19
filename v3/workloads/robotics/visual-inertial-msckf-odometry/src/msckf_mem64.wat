(module
  ;; Wasm 3.0 Memory64 Sliding Camera-Clone & Dense Covariance Slab (4 MB initial, 8 MB max)
  ;; Memory64 layout:
  ;;   0x000000 .. 0x00FFFF (64 KB): Camera-clone pose history archive (1,024 slots x 64 bytes)
  ;;       +0: f64 qw, +8: f64 qx, +16: f64 qy, +24: f64 qz
  ;;       +32: f64 px, +40: f64 py, +48: f64 pz, +56: f64 t_sec
  ;;   0x040000 .. 0x2FFFFF: 6 dense f64 matrix slots of 128 KB each (up to 128x128 f64 matrices!)
  ;;       Slot s base address = 0x040000 + s * 0x20000 (s in 0..5)
  (memory $msckf64 i64 64 128)

  (global $clone_archive_len (mut i32) (i32.const 0))

  (func (export "msckf64_reset")
    (memory.fill $msckf64 (i64.const 0) (i32.const 0) (i64.const 0x10000))
    (global.set $clone_archive_len (i32.const 0))
  )

  ;; Archive a camera-clone pose into the 64-bit history ring
  (func (export "msckf64_archive_clone")
    (param $qw f64) (param $qx f64) (param $qy f64) (param $qz f64)
    (param $px f64) (param $py f64) (param $pz f64) (param $t f64)
    (result i32)
    (local $idx i32)
    (local $addr i64)
    (local.set $idx (i32.and (global.get $clone_archive_len) (i32.const 1023)))
    (global.set $clone_archive_len (i32.add (global.get $clone_archive_len) (i32.const 1)))
    (local.set $addr (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 6)))
    (f64.store $msckf64 (local.get $addr) (local.get $qw))
    (f64.store $msckf64 (i64.add (local.get $addr) (i64.const 8)) (local.get $qx))
    (f64.store $msckf64 (i64.add (local.get $addr) (i64.const 16)) (local.get $qy))
    (f64.store $msckf64 (i64.add (local.get $addr) (i64.const 24)) (local.get $qz))
    (f64.store $msckf64 (i64.add (local.get $addr) (i64.const 32)) (local.get $px))
    (f64.store $msckf64 (i64.add (local.get $addr) (i64.const 40)) (local.get $py))
    (f64.store $msckf64 (i64.add (local.get $addr) (i64.const 48)) (local.get $pz))
    (f64.store $msckf64 (i64.add (local.get $addr) (i64.const 56)) (local.get $t))
    (local.get $idx)
  )

  (func (export "msckf64_archive_count") (result i32)
    (global.get $clone_archive_len)
  )

  (func (export "msckf64_read_clone_field") (param $idx i32) (param $field i32) (result f64)
    (f64.load $msckf64
      (i64.add
        (i64.shl (i64.extend_i32_u (i32.and (local.get $idx) (i32.const 1023))) (i64.const 6))
        (i64.shl (i64.extend_i32_u (local.get $field)) (i64.const 3))))
  )

  (func $slot_base (param $slot i32) (result i64)
    (i64.add (i64.const 0x040000) (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 17)))
  )

  (func (export "msckf64_mat_write") (param $slot i32) (param $idx i32) (param $val f64)
    (f64.store $msckf64
      (i64.add (call $slot_base (local.get $slot)) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 3)))
      (local.get $val))
  )

  (func (export "msckf64_mat_read") (param $slot i32) (param $idx i32) (result f64)
    (f64.load $msckf64
      (i64.add (call $slot_base (local.get $slot)) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 3))))
  )

  ;; Dense row-major f64 GEMM in Memory64 using Wasm 3.0 Relaxed SIMD (f64x2.relaxed_madd):
  ;;   C (m x n) = A (m x k) * B (k x n)     if trans_b == 0
  ;;   C (m x n) = A (m x k) * B^T (n x k)^T if trans_b == 1
  (func (export "msckf64_gemm_f64")
    (param $dst_slot i32) (param $a_slot i32) (param $b_slot i32)
    (param $m i32) (param $k i32) (param $n i32) (param $trans_b i32)
    (local $base_c i64) (local $base_a i64) (local $base_b i64)
    (local $i i32) (local $j i32) (local $p i32)
    (local $pa i64) (local $pb i64) (local $pc i64)
    (local $acc v128) (local $sum f64)
    (local $va v128) (local $vb v128)

    (local.set $base_c (call $slot_base (local.get $dst_slot)))
    (local.set $base_a (call $slot_base (local.get $a_slot)))
    (local.set $base_b (call $slot_base (local.get $b_slot)))

    (if (i32.eqz (local.get $trans_b))
      (then
        ;; C[i, j] = sum_p A[i, p] * B[p, j] (vectorized 2-wide along j!)
        (local.set $i (i32.const 0))
        (loop $Li
          ;; Zero row i of C
          (local.set $pc (i64.add (local.get $base_c) (i64.shl (i64.extend_i32_u (i32.mul (local.get $i) (local.get $n))) (i64.const 3))))
          (memory.fill $msckf64 (local.get $pc) (i32.const 0) (i64.shl (i64.extend_i32_u (local.get $n)) (i64.const 3)))

          (local.set $p (i32.const 0))
          (loop $Lp
            (local.set $va
              (f64x2.splat
                (f64.load $msckf64
                  (i64.add (local.get $base_a)
                    (i64.shl (i64.extend_i32_u (i32.add (i32.mul (local.get $i) (local.get $k)) (local.get $p))) (i64.const 3))))))
            (local.set $pb
              (i64.add (local.get $base_b)
                (i64.shl (i64.extend_i32_u (i32.mul (local.get $p) (local.get $n))) (i64.const 3))))

            (local.set $j (i32.const 0))
            (block $j_tail
              (loop $Lj2
                (br_if $j_tail (i32.gt_u (i32.add (local.get $j) (i32.const 2)) (local.get $n)))
                (local.set $vb (v128.load $msckf64 (i64.add (local.get $pb) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3)))))
                (v128.store $msckf64
                  (i64.add (local.get $pc) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3)))
                  (f64x2.relaxed_madd
                    (local.get $va)
                    (local.get $vb)
                    (v128.load $msckf64 (i64.add (local.get $pc) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3))))))
                (local.set $j (i32.add (local.get $j) (i32.const 2)))
                (br $Lj2)
              )
            )
            (if (i32.lt_u (local.get $j) (local.get $n))
              (then
                (f64.store $msckf64
                  (i64.add (local.get $pc) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3)))
                  (f64.add
                    (f64.load $msckf64 (i64.add (local.get $pc) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3))))
                    (f64.mul
                      (f64x2.extract_lane 0 (local.get $va))
                      (f64.load $msckf64 (i64.add (local.get $pb) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3)))))))))

            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br_if $Lp (i32.lt_u (local.get $p) (local.get $k)))
          )

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br_if $Li (i32.lt_u (local.get $i) (local.get $m)))
        )
      )
      (else
        ;; C[i, j] = sum_p A[i, p] * B[j, p] (vectorized 2-wide dot product along p!)
        (local.set $i (i32.const 0))
        (loop $LiT
          (local.set $pa (i64.add (local.get $base_a) (i64.shl (i64.extend_i32_u (i32.mul (local.get $i) (local.get $k))) (i64.const 3))))
          (local.set $pc (i64.add (local.get $base_c) (i64.shl (i64.extend_i32_u (i32.mul (local.get $i) (local.get $n))) (i64.const 3))))

          (local.set $j (i32.const 0))
          (loop $LjT
            (local.set $pb (i64.add (local.get $base_b) (i64.shl (i64.extend_i32_u (i32.mul (local.get $j) (local.get $k))) (i64.const 3))))
            (local.set $acc (f64x2.splat (f64.const 0.0)))
            (local.set $p (i32.const 0))
            (block $p_tail
              (loop $Lp2
                (br_if $p_tail (i32.gt_u (i32.add (local.get $p) (i32.const 2)) (local.get $k)))
                (local.set $acc
                  (f64x2.relaxed_madd
                    (v128.load $msckf64 (i64.add (local.get $pa) (i64.shl (i64.extend_i32_u (local.get $p)) (i64.const 3))))
                    (v128.load $msckf64 (i64.add (local.get $pb) (i64.shl (i64.extend_i32_u (local.get $p)) (i64.const 3))))
                    (local.get $acc)))
                (local.set $p (i32.add (local.get $p) (i32.const 2)))
                (br $Lp2)
              )
            )
            (local.set $sum (f64.add (f64x2.extract_lane 0 (local.get $acc)) (f64x2.extract_lane 1 (local.get $acc))))
            (if (i32.lt_u (local.get $p) (local.get $k))
              (then
                (local.set $sum
                  (f64.add (local.get $sum)
                    (f64.mul
                      (f64.load $msckf64 (i64.add (local.get $pa) (i64.shl (i64.extend_i32_u (local.get $p)) (i64.const 3))))
                      (f64.load $msckf64 (i64.add (local.get $pb) (i64.shl (i64.extend_i32_u (local.get $p)) (i64.const 3)))))))))
            (f64.store $msckf64 (i64.add (local.get $pc) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3))) (local.get $sum))

            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br_if $LjT (i32.lt_u (local.get $j) (local.get $n)))
          )

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br_if $LiT (i32.lt_u (local.get $i) (local.get $m)))
        )
      )
    )
  )
)
