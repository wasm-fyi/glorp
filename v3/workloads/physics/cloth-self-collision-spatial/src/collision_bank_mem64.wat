(module
  ;; Memory 0 imported from Zig main module (wasm64 linear memory)
  (import "main" "memory" (memory $m0 i64 1))

  ;; Auxiliary Memory 1 ($col_mem): 1 MiB i64-addressed spatial BVH & CCD contact manifold bank
  ;;   0x00000..0x3FFFF : Up to 4096 swept-AABB BVH nodes x 64 bytes
  ;;   0x40000..0x7FFFF : Up to 4096 continuous VF/EE contact records x 64 bytes
  ;;   0x80000..0x8003F : Bank counters (node_count, contact_count, vf_count, ee_count, overlap_tests, overlap_hits)
  (memory $col_mem i64 16)

  (func (export "cb_reset")
    (memory.fill $col_mem (i64.const 0x80000) (i32.const 0) (i64.const 64))
  )

  (func (export "cb_store_bvh_node") (param $idx i32) (param $src_ptr i64)
    (local $dst i64)
    (local $cnt i32)
    (if (i32.lt_u (local.get $idx) (i32.const 4096))
      (then
        (local.set $dst (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 6)))
        (memory.copy $col_mem $m0 (local.get $dst) (local.get $src_ptr) (i64.const 64))
        (local.set $cnt (i32.load $col_mem (i64.const 0x80000)))
        (if (i32.ge_u (local.get $idx) (local.get $cnt))
          (then
            (i32.store $col_mem (i64.const 0x80000) (i32.add (local.get $idx) (i32.const 1)))
          )
        )
      )
    )
  )

  ;; Directly evaluates 3D swept-AABB overlap between BVH nodes `idx_a` and `idx_b`
  ;; stored inside auxiliary Memory64 bank $col_mem, updating overlap telemetry.
  (func (export "cb_aabb_overlap") (param $idx_a i32) (param $idx_b i32) (result i32)
    (local $pa i64)
    (local $pb i64)
    (local $hit i32)

    ;; Increment total overlap test counter in $col_mem
    (i64.store $col_mem (i64.const 0x80010)
      (i64.add (i64.load $col_mem (i64.const 0x80010)) (i64.const 1))
    )

    (local.set $pa (i64.shl (i64.extend_i32_u (local.get $idx_a)) (i64.const 6)))
    (local.set $pb (i64.shl (i64.extend_i32_u (local.get $idx_b)) (i64.const 6)))

    (local.set $hit (i32.const 1))
    (if (f64.gt (f64.load $col_mem (local.get $pa)) (f64.load $col_mem (i64.add (local.get $pb) (i64.const 24))))
      (then (return (i32.const 0)))
    )
    (if (f64.lt (f64.load $col_mem (i64.add (local.get $pa) (i64.const 24))) (f64.load $col_mem (local.get $pb)))
      (then (return (i32.const 0)))
    )
    (if (f64.gt (f64.load $col_mem (i64.add (local.get $pa) (i64.const 8))) (f64.load $col_mem (i64.add (local.get $pb) (i64.const 32))))
      (then (return (i32.const 0)))
    )
    (if (f64.lt (f64.load $col_mem (i64.add (local.get $pa) (i64.const 32))) (f64.load $col_mem (i64.add (local.get $pb) (i64.const 8))))
      (then (return (i32.const 0)))
    )
    (if (f64.gt (f64.load $col_mem (i64.add (local.get $pa) (i64.const 16))) (f64.load $col_mem (i64.add (local.get $pb) (i64.const 40))))
      (then (return (i32.const 0)))
    )
    (if (f64.lt (f64.load $col_mem (i64.add (local.get $pa) (i64.const 40))) (f64.load $col_mem (i64.add (local.get $pb) (i64.const 16))))
      (then (return (i32.const 0)))
    )

    (i64.store $col_mem (i64.const 0x80018)
      (i64.add (i64.load $col_mem (i64.const 0x80018)) (i64.const 1))
    )
    (local.get $hit)
  )

  ;; Appends a 64-byte continuous VF/EE contact manifold record from Memory 0 into $col_mem
  (func (export "cb_push_contact") (param $src_ptr i64) (result i32)
    (local $cnt i32)
    (local $slot i32)
    (local $dst i64)
    (local $kind i32)

    (local.set $cnt (i32.load $col_mem (i64.const 0x80004)))
    (local.set $slot (i32.and (local.get $cnt) (i32.const 4095)))
    (local.set $dst (i64.add (i64.const 0x40000) (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 6))))
    (memory.copy $col_mem $m0 (local.get $dst) (local.get $src_ptr) (i64.const 64))

    (i32.store $col_mem (i64.const 0x80004) (i32.add (local.get $cnt) (i32.const 1)))

    ;; Update VF / EE telemetry from contact kind at +40
    (local.set $kind (i32.load $col_mem (i64.add (local.get $dst) (i64.const 40))))
    (if (i32.eq (local.get $kind) (i32.const 1))
      (then
        (i32.store $col_mem (i64.const 0x80008) (i32.add (i32.load $col_mem (i64.const 0x80008)) (i32.const 1)))
      )
      (else
        (if (i32.eq (local.get $kind) (i32.const 2))
          (then
            (i32.store $col_mem (i64.const 0x8000C) (i32.add (i32.load $col_mem (i64.const 0x8000C)) (i32.const 1)))
          )
        )
      )
    )
    (local.get $cnt)
  )

  ;; Computes an FNV-1a 64-bit digest over $col_mem header counters and stored contact headers
  (func (export "cb_bank_digest") (result i64)
    (local $h i64)
    (local $cnt i32)
    (local $lim i32)
    (local $i i32)
    (local $off i64)
    (local $w i64)

    (local.set $h (i64.const 0xcbf29ce484222325))
    ;; Fold 64-byte header (8 x i64 words)
    (local.set $i (i32.const 0))
    (block $hdr_done
      (loop $hdr_lp
        (br_if $hdr_done (i32.ge_u (local.get $i) (i32.const 8)))
        (local.set $w (i64.load $col_mem (i64.add (i64.const 0x80000) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $w)) (i64.const 0x100000001b3)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $hdr_lp)
      )
    )

    ;; Fold integer contact topology fields (+40..+63 = 3 x i64 words) of stored contact records
    (local.set $cnt (i32.load $col_mem (i64.const 0x80004)))
    (local.set $lim (select (i32.const 4096) (local.get $cnt) (i32.gt_u (local.get $cnt) (i32.const 4096))))
    (local.set $i (i32.const 0))
    (block $c_done
      (loop $c_lp
        (br_if $c_done (i32.ge_u (local.get $i) (local.get $lim)))
        (local.set $off (i64.add (i64.const 0x40028) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 6))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $col_mem (local.get $off))) (i64.const 0x100000001b3)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $col_mem (i64.add (local.get $off) (i64.const 8)))) (i64.const 0x100000001b3)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $col_mem (i64.add (local.get $off) (i64.const 16)))) (i64.const 0x100000001b3)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $c_lp)
      )
    )

    (local.get $h)
  )
)
