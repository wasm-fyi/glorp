(module
  (import "env" "memory" (memory $m0 1))

  ;; Private Wasm 3.0 multi-memory bank ($pyr_mem, 6 pages = 384 KiB):
  ;; Stores 4-scale VIF Gaussian pyramids (Ref & Dis) + 4-scale ADM wavelet subbands
  (memory $pyr_mem 6)

  ;; Wasm 3.0 extended-const offsets inside $pyr_mem (f32 planes)
  ;; Scale 0: 128x96 = 12,288 f32 = 49,152 B
  ;; Scale 1: 64x48  =  3,072 f32 = 12,288 B
  ;; Scale 2: 32x24  =    768 f32 =  3,072 B
  ;; Scale 3: 16x12  =    192 f32 =    768 B
  (global $REF_PYR_BASE i32 (i32.const 0))
  (global $DIS_PYR_BASE i32 (i32.add (i32.mul (i32.const 16384) (i32.const 4)) (i32.const 4096)))
  (global $ADM_SUB_BASE i32 (i32.mul (i32.const 69632) (i32.const 2)))

  (func (export "vmaf_pyr_reset")
    (memory.fill $pyr_mem (i32.const 0) (i32.const 0) (i32.const 327680))
  )

  ;; Store an f32 plane from $m0 into $pyr_mem at bank slot (0=ref_pyr, 1=dis_pyr, 2=adm_sub) + byte_off
  (func (export "vmaf_store_plane") (param $bank i32) (param $byte_off i32) (param $src_ptr i32) (param $nbytes i32)
    (local $base i32)
    (local.set $base
      (if (result i32) (i32.eq (local.get $bank) (i32.const 0))
        (then (global.get $REF_PYR_BASE))
        (else
          (if (result i32) (i32.eq (local.get $bank) (i32.const 1))
            (then (global.get $DIS_PYR_BASE))
            (else (global.get $ADM_SUB_BASE))
          )
        )
      )
    )
    (memory.copy $pyr_mem $m0 (i32.add (local.get $base) (local.get $byte_off)) (local.get $src_ptr) (local.get $nbytes))
  )

  (func (export "vmaf_load_plane") (param $bank i32) (param $byte_off i32) (param $dst_ptr i32) (param $nbytes i32)
    (local $base i32)
    (local.set $base
      (if (result i32) (i32.eq (local.get $bank) (i32.const 0))
        (then (global.get $REF_PYR_BASE))
        (else
          (if (result i32) (i32.eq (local.get $bank) (i32.const 1))
            (then (global.get $DIS_PYR_BASE))
            (else (global.get $ADM_SUB_BASE))
          )
        )
      )
    )
    (memory.copy $m0 $pyr_mem (local.get $dst_ptr) (i32.add (local.get $base) (local.get $byte_off)) (local.get $nbytes))
  )

  ;; Tail-recursive L1 subband energy sum inside $pyr_mem (uses Wasm 3.0 return_call)
  (func $tail_sum_q16 (param $addr i32) (param $rem i32) (param $acc i64) (result i64)
    (local $v f32)
    (local $q i64)
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then (return (local.get $acc)))
    )
    (local.set $v (f32.abs (f32.load $pyr_mem (local.get $addr))))
    (local.set $q (i64.trunc_f32_s (f32.mul (local.get $v) (f32.const 256.0))))
    (return_call $tail_sum_q16
      (i32.add (local.get $addr) (i32.const 4))
      (i32.sub (local.get $rem) (i32.const 1))
      (i64.add (local.get $acc) (local.get $q))
    )
  )

  (func (export "vmaf_adm_subband_l1_q8") (param $byte_off i32) (param $count i32) (result i64)
    (return_call $tail_sum_q16
      (i32.add (global.get $ADM_SUB_BASE) (local.get $byte_off))
      (local.get $count)
      (i64.const 0)
    )
  )
)
