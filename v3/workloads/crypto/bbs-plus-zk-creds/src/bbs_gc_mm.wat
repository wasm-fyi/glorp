(module
  (import "env" "memory" (memory $mem0 1))
  ;; Auxiliary memory 1 ($cred_mem) for BLS12-381 issuer generator bases H_0..H_8 and Fiat-Shamir challenge buffer
  (memory $cred_mem 1)

  ;; Wasm 3.0 GC types for anonymous credential schema & selective-disclosure proof transcript
  (rec
    (type $attr_entry (struct
      (field $idx i32)
      (field $disclosed i32)
      (field $digest i64)
    ))
    (type $attr_arr (array (mut (ref null $attr_entry))))
    (type $spk_transcript (struct
      (field $cred_id i32)
      (field $num_attrs i32)
      (field $num_disclosed i32)
      (field $challenge_lo i64)
      (field $challenge_hi i64)
      (field $attrs (ref $attr_arr))
    ))
  )

  (global $MAX_ATTRS i32 (i32.const 16))
  (global $cur_attrs (mut (ref null $attr_arr)) (ref.null $attr_arr))
  (global $cur_tx (mut (ref null $spk_transcript)) (ref.null $spk_transcript))

  (func (export "bbs_gc_reset")
    (memory.fill $cred_mem (i32.const 0) (i32.const 0) (i32.const 8192))
    (global.set $cur_attrs (array.new $attr_arr (ref.null $attr_entry) (global.get $MAX_ATTRS)))
    (global.set $cur_tx (ref.null $spk_transcript))
  )

  ;; Copy serialized G1 generator (96 bytes) from $mem0 into $cred_mem[slot * 96]
  (func (export "bbs_mm_store_gen") (param $slot i32) (param $src_ptr i32)
    (local $dst i32)
    (local $i i32)
    (local.set $dst (i32.mul (local.get $slot) (i32.const 96)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 96)))
        (i32.store8 $cred_mem
          (i32.add (local.get $dst) (local.get $i))
          (i32.load8_u $mem0 (i32.add (local.get $src_ptr) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Load serialized G1 generator (96 bytes) from $cred_mem[slot * 96] into $mem0[dst_ptr]
  (func (export "bbs_mm_load_gen") (param $slot i32) (param $dst_ptr i32)
    (local $src i32)
    (local $i i32)
    (local.set $src (i32.mul (local.get $slot) (i32.const 96)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 96)))
        (i32.store8 $mem0
          (i32.add (local.get $dst_ptr) (local.get $i))
          (i32.load8_u $cred_mem (i32.add (local.get $src) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func (export "bbs_gc_register_attr") (param $idx i32) (param $disclosed i32) (param $digest i64)
    (local $arr (ref $attr_arr))
    (local.set $arr (ref.as_non_null (global.get $cur_attrs)))
    (if (i32.lt_u (local.get $idx) (global.get $MAX_ATTRS))
      (then
        (array.set $attr_arr (local.get $arr) (local.get $idx)
          (struct.new $attr_entry (local.get $idx) (local.get $disclosed) (local.get $digest)))
      )
    )
  )

  (func (export "bbs_gc_commit_transcript") (param $cred_id i32) (param $num_attrs i32) (param $num_disclosed i32) (param $c_lo i64) (param $c_hi i64) (result i64)
    (local $arr (ref $attr_arr))
    (local $tx (ref $spk_transcript))
    (local $i i32)
    (local $entry (ref null $attr_entry))
    (local $ent (ref $attr_entry))
    (local $acc i64)

    (local.set $arr (ref.as_non_null (global.get $cur_attrs)))
    (local.set $tx
      (struct.new $spk_transcript
        (local.get $cred_id)
        (local.get $num_attrs)
        (local.get $num_disclosed)
        (local.get $c_lo)
        (local.get $c_hi)
        (local.get $arr)))
    (global.set $cur_tx (local.get $tx))

    (local.set $acc (i64.xor (local.get $c_lo) (i64.rotl (local.get $c_hi) (i64.const 17))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $num_attrs)))
        (local.set $entry (array.get $attr_arr (struct.get $spk_transcript $attrs (local.get $tx)) (local.get $i)))
        (block $skip
          (local.set $ent (br_on_null $skip (local.get $entry)))
          ;; Include only disclosed attributes in the verifier's GC transcript fold
          (if (struct.get $attr_entry $disclosed (local.get $ent))
            (then
              (local.set $acc
                (i64.mul
                  (i64.xor (local.get $acc) (struct.get $attr_entry $digest (local.get $ent)))
                  (i64.const 1099511628211)))
              ;; Mirror disclosed attribute digest into $cred_mem[4096 + idx*8]
              (i64.store $cred_mem
                (i32.add (i32.const 4096) (i32.shl (struct.get $attr_entry $idx (local.get $ent)) (i32.const 3)))
                (struct.get $attr_entry $digest (local.get $ent)))
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
