(module
  (import "env" "memory" (memory $mem i64 1))

  (tag $tag_pkt_bounds (param i32 i32)) ;; (declared_len, buf_len)
  (tag $tag_avp_len (param i32 i32))    ;; (offset, avp_len)
  (tag $tag_vsa_corrupt (param i32 i32)) ;; (vendor_id, vlen)

  (func $validate_radius_inner (param $ptr i64) (param $buf_len i32) (result i32)
    (local $pkt_len i32)
    (local $pos i32)
    (local $atype i32)
    (local $alen i32)
    (local $vpos i32)
    (local $vend i32)
    (local $vid i32)
    (local $vlen i32)
    (local $cnt i32)

    (if (i32.lt_u (local.get $buf_len) (i32.const 20))
      (then (throw $tag_pkt_bounds (i32.const 20) (local.get $buf_len)))
    )

    ;; Big-endian 16-bit Length at offset 2..3
    (local.set $pkt_len
      (i32.or
        (i32.shl (i32.load8_u $mem (i64.add (local.get $ptr) (i64.const 2))) (i32.const 8))
        (i32.load8_u $mem (i64.add (local.get $ptr) (i64.const 3)))))

    (if (i32.or
          (i32.lt_u (local.get $pkt_len) (i32.const 20))
          (i32.or (i32.gt_u (local.get $pkt_len) (i32.const 4096))
                  (i32.gt_u (local.get $pkt_len) (local.get $buf_len))))
      (then (throw $tag_pkt_bounds (local.get $pkt_len) (local.get $buf_len)))
    )

    (local.set $pos (i32.const 20))
    (local.set $cnt (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $pos) (local.get $pkt_len)))
        (if (i32.gt_u (i32.add (local.get $pos) (i32.const 2)) (local.get $pkt_len))
          (then (throw $tag_avp_len (local.get $pos) (i32.const 0)))
        )

        (local.set $atype (i32.load8_u $mem (i64.add (local.get $ptr) (i64.extend_i32_u (local.get $pos)))))
        (local.set $alen (i32.load8_u $mem (i64.add (local.get $ptr) (i64.extend_i32_u (i32.add (local.get $pos) (i32.const 1))))))

        ;; RFC 2865: AVP length must be >= 2 (at most 253 value bytes => total <= 255) and within pkt_len
        (if (i32.or
              (i32.lt_u (local.get $alen) (i32.const 2))
              (i32.gt_u (i32.add (local.get $pos) (local.get $alen)) (local.get $pkt_len)))
          (then (throw $tag_avp_len (local.get $pos) (local.get $alen)))
        )

        ;; Vendor-Specific Attribute (Type = 26): must have >= 6 bytes (4-byte Vendor-Id + sub-AVP)
        (if (i32.eq (local.get $atype) (i32.const 26))
          (then
            (if (i32.lt_u (local.get $alen) (i32.const 8))
              (then (throw $tag_vsa_corrupt (i32.const 0) (local.get $alen)))
            )
            (local.set $vid
              (i32.or
                (i32.or
                  (i32.shl (i32.load8_u $mem (i64.add (local.get $ptr) (i64.extend_i32_u (i32.add (local.get $pos) (i32.const 2))))) (i32.const 24))
                  (i32.shl (i32.load8_u $mem (i64.add (local.get $ptr) (i64.extend_i32_u (i32.add (local.get $pos) (i32.const 3))))) (i32.const 16)))
                (i32.or
                  (i32.shl (i32.load8_u $mem (i64.add (local.get $ptr) (i64.extend_i32_u (i32.add (local.get $pos) (i32.const 4))))) (i32.const 8))
                  (i32.load8_u $mem (i64.add (local.get $ptr) (i64.extend_i32_u (i32.add (local.get $pos) (i32.const 5))))))))

            (local.set $vpos (i32.add (local.get $pos) (i32.const 6)))
            (local.set $vend (i32.add (local.get $pos) (local.get $alen)))
            (block $vdone
              (loop $vlp
                (br_if $vdone (i32.ge_u (local.get $vpos) (local.get $vend)))
                (if (i32.gt_u (i32.add (local.get $vpos) (i32.const 2)) (local.get $vend))
                  (then (throw $tag_vsa_corrupt (local.get $vid) (i32.const 0)))
                )
                (local.set $vlen (i32.load8_u $mem (i64.add (local.get $ptr) (i64.extend_i32_u (i32.add (local.get $vpos) (i32.const 1))))))
                (if (i32.or
                      (i32.lt_u (local.get $vlen) (i32.const 2))
                      (i32.gt_u (i32.add (local.get $vpos) (local.get $vlen)) (local.get $vend)))
                  (then (throw $tag_vsa_corrupt (local.get $vid) (local.get $vlen)))
                )
                (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
                (local.set $vpos (i32.add (local.get $vpos) (local.get $vlen)))
                (br $vlp)
              )
            )
          )
        )

        (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
        (local.set $pos (i32.add (local.get $pos) (local.get $alen)))
        (br $lp)
      )
    )
    (local.get $cnt)
  )

  ;; Guarded validator using Wasm 3.0 try_table + catch
  (func (export "radius_guard_validate_frame") (param $ptr i64) (param $buf_len i32) (result i32)
    (local $a i32)
    (local $b i32)
    (block $on_vsa (result i32 i32)
      (block $on_avp (result i32 i32)
        (block $on_bounds (result i32 i32)
          (try_table
            (catch $tag_pkt_bounds $on_bounds)
            (catch $tag_avp_len $on_avp)
            (catch $tag_vsa_corrupt $on_vsa)
            (return (call $validate_radius_inner (local.get $ptr) (local.get $buf_len)))
          )
        )
        (local.set $b) (local.set $a)
        (return (i32.sub (i32.const -1000) (i32.xor (local.get $a) (local.get $b))))
      )
      (local.set $b) (local.set $a)
      (return (i32.sub (i32.const -2000) (i32.xor (local.get $a) (local.get $b))))
    )
    (local.set $b) (local.set $a)
    (i32.sub (i32.const -3000) (i32.xor (local.get $a) (local.get $b)))
  )
)
