(module
  (import "env" "memory" (memory $mem0 1))
  ;; Private Wasm 3.0 multi-memory bank holding flared brass bore waveguide arrays:
  ;;   REFL_OFF  = 0x0000 (64 * f32 reflection coefficients k_j)
  ;;   PFWD_OFF  = 0x0400 (64 * f32 forward traveling pressure waves p+)
  ;;   PBAK_OFF  = 0x0800 (64 * f32 backward traveling pressure waves p-)
  ;;   Z0_OFF    = 0x0C00 (64 * f32 local characteristic acoustic impedances Z_j)
  (memory $bore_mem 2)

  ;; Extended-const offsets inside $bore_mem
  (global $REFL_OFF i32 (i32.const 0))
  (global $PFWD_OFF i32 (i32.add (i32.mul (i32.const 1024) (i32.const 1)) (i32.const 0)))
  (global $PBAK_OFF i32 (i32.add (i32.mul (i32.const 1024) (i32.const 2)) (i32.const 0)))
  (global $Z0_OFF   i32 (i32.add (i32.mul (i32.const 1024) (i32.const 3)) (i32.const 0)))

  ;; Deterministic extended-const data segment anchoring trumpet/trombone impedance baseline
  (data (memory $bore_mem) (offset (i32.add (i32.mul (i32.const 1024) (i32.const 4)) (i32.const 0)))
    "\00\00\80\3f\cd\cc\4c\3f\00\00\00\40\9a\99\19\40")

  (func (export "bore_reset")
    (memory.fill $bore_mem (i32.const 0) (i32.const 0) (i32.const 4096))
  )

  ;; Upload reflection coefficients and characteristic impedances from mem0 into private $bore_mem
  (func (export "bore_upload_profile") (param $refl_src i32) (param $z0_src i32) (param $segs i32)
    (local $bytes i32)
    (local.set $bytes (i32.shl (local.get $segs) (i32.const 2)))
    (memory.copy $bore_mem $mem0 (global.get $REFL_OFF) (local.get $refl_src) (local.get $bytes))
    (memory.copy $bore_mem $mem0 (global.get $Z0_OFF)   (local.get $z0_src)   (local.get $bytes))
  )

  ;; Read/write boundary traveling waves at mouthpiece (idx=0) or bell (idx=segs-1)
  (func (export "bore_inject_mouthpiece") (param $p_fwd f32)
    (f32.store $bore_mem (global.get $PFWD_OFF) (local.get $p_fwd))
  )

  (func (export "bore_read_mouthpiece_back") (result f32)
    (f32.load $bore_mem (global.get $PBAK_OFF))
  )

  (func (export "bore_read_bell_fwd") (param $segs i32) (result f32)
    (f32.load $bore_mem
      (i32.add (global.get $PFWD_OFF) (i32.shl (i32.sub (local.get $segs) (i32.const 1)) (i32.const 2))))
  )

  (func (export "bore_inject_bell_back") (param $segs i32) (param $p_bak f32)
    (f32.store $bore_mem
      (i32.add (global.get $PBAK_OFF) (i32.shl (i32.sub (local.get $segs) (i32.const 1)) (i32.const 2)))
      (local.get $p_bak))
  )

  ;; Tail-recursive Kelly-Lochbaum scattering junction sweep across [idx .. end_idx - 1]:
  ;; At junction j between segment j and j+1 with reflection coeff r_j:
  ;;   w = r_j * (p+_j - p-_{j+1})
  ;;   next_p+_{j+1} = p+_j + w   (transmitted forward)
  ;;   next_p-_j     = p-_{j+1} + w (reflected backward)
  ;; Uses tail-call (return_call) across junctions!
  (func $kl_scatter_rec (param $j i32) (param $end_idx i32) (param $damping f32)
    (local $off_j i32)
    (local $off_n i32)
    (local $pf f32)
    (local $pb f32)
    (local $r f32)
    (local $w f32)
    (if (i32.ge_s (local.get $j) (local.get $end_idx))
      (then (return))
    )
    (local.set $off_j (i32.shl (local.get $j) (i32.const 2)))
    (local.set $off_n (i32.shl (i32.add (local.get $j) (i32.const 1)) (i32.const 2)))
    (local.set $pf (f32.load $bore_mem (i32.add (global.get $PFWD_OFF) (local.get $off_j))))
    (local.set $pb (f32.load $bore_mem (i32.add (global.get $PBAK_OFF) (local.get $off_n))))
    (local.set $r  (f32.load $bore_mem (i32.add (global.get $REFL_OFF) (local.get $off_j))))
    (local.set $w  (f32.mul (local.get $r) (f32.sub (local.get $pf) (local.get $pb))))

    (f32.store $bore_mem (i32.add (global.get $PFWD_OFF) (local.get $off_n))
      (f32.mul (f32.add (local.get $pf) (local.get $w)) (local.get $damping)))
    (f32.store $bore_mem (i32.add (global.get $PBAK_OFF) (local.get $off_j))
      (f32.mul (f32.add (local.get $pb) (local.get $w)) (local.get $damping)))

    (return_call $kl_scatter_rec
      (i32.add (local.get $j) (i32.const 1))
      (local.get $end_idx)
      (local.get $damping))
  )

  (func (export "bore_scatter_step") (param $segs i32) (param $damping f32)
    (return_call $kl_scatter_rec (i32.const 0) (i32.sub (local.get $segs) (i32.const 1)) (local.get $damping))
  )

  ;; Snapshot all traveling wave nodes from private $bore_mem into mem0 for SIMD energy/radiation pass
  (func (export "bore_snapshot_waves") (param $dst_pf i32) (param $dst_pb i32) (param $segs i32)
    (local $bytes i32)
    (local.set $bytes (i32.shl (local.get $segs) (i32.const 2)))
    (memory.copy $mem0 $bore_mem (local.get $dst_pf) (global.get $PFWD_OFF) (local.get $bytes))
    (memory.copy $mem0 $bore_mem (local.get $dst_pb) (global.get $PBAK_OFF) (local.get $bytes))
  )
)
