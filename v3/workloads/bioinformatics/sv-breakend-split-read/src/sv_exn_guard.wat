(module
  ;; Wasm 3.0 Exception Handling + Multivalue SV pair orientation classifier
  ;; sv_type: 0=concordant, 1=DEL, 2=DUP, 3=INV, 4=BND
  ;; error codes (neg): -1=low_mapq, -2=bad_coords
  (tag $tag_low_mapq (param i32))
  (tag $tag_bad_coords (param i32 i32))

  (func $classify_pair_mv
    (param $chr1 i32) (param $pos1 i32) (param $st1 i32)
    (param $chr2 i32) (param $pos2 i32) (param $st2 i32)
    (param $mapq i32) (param $isize_max i32)
    (result i32 i32 i32)
    (local $span i32)
    (local $dev i32)

    (if (i32.lt_s (local.get $mapq) (i32.const 20))
      (then (throw $tag_low_mapq (local.get $mapq)))
    )
    (if (i32.or (i32.lt_s (local.get $pos1) (i32.const 0))
                (i32.lt_s (local.get $pos2) (i32.const 0)))
      (then (throw $tag_bad_coords (local.get $pos1) (local.get $pos2)))
    )

    ;; Inter-chromosomal translocation (BND)
    (if (i32.ne (local.get $chr1) (local.get $chr2))
      (then
        (return (i32.const 4) (i32.const 0) (local.get $mapq))
      )
    )

    (local.set $span (i32.sub (local.get $pos2) (local.get $pos1)))
    (if (i32.lt_s (local.get $span) (i32.const 0))
      (then (local.set $span (i32.sub (i32.const 0) (local.get $span))))
    )

    ;; Same-strand pair (++/--) -> Inversion (INV)
    (if (i32.eq (local.get $st1) (local.get $st2))
      (then
        (return (i32.const 3) (local.get $span) (local.get $mapq))
      )
    )

    ;; Outward orientation (-+ when pos1 <= pos2, or +- when pos1 > pos2) -> Tandem DUP
    (if (i32.or
          (i32.and (i32.le_s (local.get $pos1) (local.get $pos2))
                   (i32.and (i32.eq (local.get $st1) (i32.const 1)) (i32.eq (local.get $st2) (i32.const 0))))
          (i32.and (i32.gt_s (local.get $pos1) (local.get $pos2))
                   (i32.and (i32.eq (local.get $st1) (i32.const 0)) (i32.eq (local.get $st2) (i32.const 1)))))
      (then
        (return (i32.const 2) (local.get $span) (local.get $mapq))
      )
    )

    ;; Inward pair (+-) with abnormally large insert size -> Deletion (DEL)
    (if (i32.gt_s (local.get $span) (local.get $isize_max))
      (then
        (local.set $dev (i32.sub (local.get $span) (local.get $isize_max)))
        (return (i32.const 1) (local.get $dev) (local.get $span))
      )
    )

    ;; Concordant pair
    (i32.const 0)
    (local.get $span)
    (i32.const 0)
  )

  ;; Packs multivalue (sv_type, v1, v2) into i64:
  ;;   bits 0..7   = (sv_type & 0xFF) or 0xFF (-1) / 0xFE (-2) on caught exception
  ;;   bits 8..35  = v1 (28-bit)
  ;;   bits 36..63 = v2 (28-bit)
  (func (export "sv_classify_pair_guard")
    (param $chr1 i32) (param $pos1 i32) (param $st1 i32)
    (param $chr2 i32) (param $pos2 i32) (param $st2 i32)
    (param $mapq i32) (param $isize_max i32)
    (result i64)
    (local $sv i32)
    (local $v1 i32)
    (local $v2 i32)
    (local $a i32)
    (local $b i32)

    (block $on_bad_coords (result i32 i32)
      (block $on_low_mapq (result i32)
        (try_table
          (catch $tag_low_mapq $on_low_mapq)
          (catch $tag_bad_coords $on_bad_coords)
          (call $classify_pair_mv
            (local.get $chr1) (local.get $pos1) (local.get $st1)
            (local.get $chr2) (local.get $pos2) (local.get $st2)
            (local.get $mapq) (local.get $isize_max)
          )
          (local.set $v2)
          (local.set $v1)
          (local.set $sv)
          (return
            (i64.or
              (i64.extend_i32_u (i32.and (local.get $sv) (i32.const 255)))
              (i64.or
                (i64.shl (i64.extend_i32_u (i32.and (local.get $v1) (i32.const 268435455))) (i64.const 8))
                (i64.shl (i64.extend_i32_u (i32.and (local.get $v2) (i32.const 268435455))) (i64.const 36))
              )
            )
          )
        )
      )
      (local.set $a)
      (return (i64.or (i64.const 255) (i64.shl (i64.extend_i32_u (i32.and (local.get $a) (i32.const 255))) (i64.const 8))))
    )
    (local.set $b)
    (local.set $a)
    (i64.or (i64.const 254)
      (i64.shl (i64.extend_i32_u (i32.and (i32.xor (local.get $a) (local.get $b)) (i32.const 255))) (i64.const 8)))
  )
)
