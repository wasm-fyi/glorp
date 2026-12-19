(module
  (import "main" "memory" (memory $mem0 1))

  (tag $exn_bad_cookie (param i32))
  (tag $exn_tlv_trunc (param i32 i32 i32))
  (tag $exn_bad_len (param i32 i32))
  (tag $exn_bad_overload (param i32))

  (global $fault_acc (mut i32) (i32.const 0))

  (func (export "dhcp_exn_reset")
    (global.set $fault_acc (i32.const 0))
  )

  (func (export "dhcp_exn_fault_digest") (result i32)
    (global.get $fault_acc)
  )

  ;; Branch-hinted TLV scanner over an options slice [ptr, ptr+len):
  ;; Counts normal TLVs, handles PAD(0) & END(255) with @metadata.code.branch_hint,
  ;; validates Option 53 (len==1), Option 52 (len==1, val in 1..3), and throws Wasm exceptions on truncation.
  (func $scan_tlv_inner (param $ptr i32) (param $len i32) (param $out_overload i32) (result i32)
    (local $pos i32)
    (local $code i32)
    (local $olen i32)
    (local $count i32)
    (local $ov i32)

    (local.set $pos (i32.const 0))
    (local.set $count (i32.const 0))
    (i32.store (local.get $out_overload) (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $pos) (local.get $len)))
        (local.set $code (i32.load8_u (i32.add (local.get $ptr) (local.get $pos))))

        ;; PAD (0): skip single byte (unlikely relative to data TLVs)
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (local.get $code) (i32.const 0))
          (then
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (br $lp)
          )
        )

        ;; END (255): stop scanning current area
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (local.get $code) (i32.const 255))
          (then
            (br $done)
          )
        )

        ;; Normal TLV: must have length byte
        (@metadata.code.branch_hint "\00")
        (if (i32.ge_u (i32.add (local.get $pos) (i32.const 1)) (local.get $len))
          (then
            (throw $exn_tlv_trunc (local.get $code) (i32.const 0) (i32.sub (local.get $len) (local.get $pos)))
          )
        )
        (local.set $olen (i32.load8_u (i32.add (local.get $ptr) (i32.add (local.get $pos) (i32.const 1)))))
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (i32.add (i32.add (local.get $pos) (i32.const 2)) (local.get $olen)) (local.get $len))
          (then
            (throw $exn_tlv_trunc (local.get $code) (local.get $olen) (i32.sub (local.get $len) (local.get $pos)))
          )
        )

        ;; Option 53 (DHCP Message Type): length must be 1
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (local.get $code) (i32.const 53))
          (then
            (if (i32.ne (local.get $olen) (i32.const 1))
              (then (throw $exn_bad_len (local.get $code) (local.get $olen)))
            )
          )
        )

        ;; Option 52 (Option Overload): length == 1 and value in 1..3
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (local.get $code) (i32.const 52))
          (then
            (if (i32.ne (local.get $olen) (i32.const 1))
              (then (throw $exn_bad_len (local.get $code) (local.get $olen)))
            )
            (local.set $ov (i32.load8_u (i32.add (local.get $ptr) (i32.add (local.get $pos) (i32.const 2)))))
            (if (i32.or (i32.lt_u (local.get $ov) (i32.const 1)) (i32.gt_u (local.get $ov) (i32.const 3)))
              (then (throw $exn_bad_overload (local.get $ov)))
            )
            (i32.store (local.get $out_overload) (local.get $ov))
          )
        )

        (local.set $count (i32.add (local.get $count) (i32.const 1)))
        (local.set $pos (i32.add (local.get $pos) (i32.add (i32.const 2) (local.get $olen))))
        (br $lp)
      )
    )
    (local.get $count)
  )

  ;; Guarded TLV scan catching Wasm 3.0 exceptions via try_table + catch_ref/throw_ref.
  (func (export "dhcp_scan_options_guard") (param $ptr i32) (param $len i32) (param $out_overload i32) (result i32)
    (local $a0 i32)
    (local $a1 i32)
    (local $a2 i32)
    (local $ex exnref)
    (block $on_ov (result i32)
      (block $on_len (result i32 i32)
        (block $on_trunc (result i32 i32 i32)
          (try_table
            (catch $exn_tlv_trunc $on_trunc)
            (catch $exn_bad_len $on_len)
            (catch $exn_bad_overload $on_ov)
            (block $rethrow_trunc (result i32 i32 i32 exnref)
              (try_table (catch_ref $exn_tlv_trunc $rethrow_trunc)
                (return (call $scan_tlv_inner (local.get $ptr) (local.get $len) (local.get $out_overload)))
              )
              (return (i32.const 0))
            )
            (local.set $ex)
            (local.set $a2)
            (local.set $a1)
            (local.set $a0)
            (throw_ref (local.get $ex))
          )
          (return (i32.const 0))
        )
        (local.set $a2)
        (local.set $a1)
        (local.set $a0)
        (global.set $fault_acc
          (i32.xor (i32.mul (global.get $fault_acc) (i32.const 131))
                   (i32.xor (i32.shl (local.get $a0) (i32.const 8)) (i32.add (local.get $a1) (local.get $a2)))))
        (return (i32.const -1))
      )
      (local.set $a1)
      (local.set $a0)
      (global.set $fault_acc
        (i32.xor (i32.mul (global.get $fault_acc) (i32.const 131))
                 (i32.xor (i32.shl (local.get $a0) (i32.const 4)) (local.get $a1))))
      (return (i32.const -2))
    )
    (local.set $a0)
    (global.set $fault_acc
      (i32.xor (i32.mul (global.get $fault_acc) (i32.const 131)) (i32.add (local.get $a0) (i32.const 52))))
    (i32.const -3)
  )

  (func (export "dhcp_raise_bad_cookie") (param $cookie i32) (result i32)
    (local $x i32)
    (block $on_cookie (result i32)
      (try_table (catch $exn_bad_cookie $on_cookie)
        (throw $exn_bad_cookie (local.get $cookie))
      )
      (return (i32.const 0))
    )
    (local.set $x)
    (global.set $fault_acc (i32.xor (i32.mul (global.get $fault_acc) (i32.const 131)) (local.get $x)))
    (i32.const -4)
  )
)
