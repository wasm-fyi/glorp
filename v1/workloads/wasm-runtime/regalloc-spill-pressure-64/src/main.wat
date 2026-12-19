(module
  ;; ============================================================================
  ;; regalloc-spill-pressure-64 (Wasm 1.0 MVP)
  ;; 64-live-value SSA register-pressure & stack-spilling stress benchmark.
  ;;
  ;; Architecture:
  ;;   1. $kernel_dual_file_64:
  ;;      Holds 32 live i64 locals ($i0..$i31) + 32 live f64 locals ($f0..$f31)
  ;;      simultaneously live across 3-level nested loops (32 x 16 x 8 = 4096
  ;;      inner steps), dense local.tee expression webs with long-distance
  ;;      interference strides, if/else CFG diamonds, cross-domain int<->float
  ;;      coupling, and call-clobber spill barriers ($clobber_i64_8, $clobber_f64_8).
  ;;   2. $kernel_brtable_phi_64:
  ;;      Holds 48 live i64 locals ($r0..$r47) + 16 live f64 locals ($x0..$x15)
  ;;      simultaneously live across 2-level nested loops (64 x 32 = 2048 steps)
  ;;      with a 4-way br_table CFG diamond forcing multi-predecessor SSA phi
  ;;      resolution and severe GPR register spilling on both x86-64 and ARM64.
  ;;
  ;; All f64 recurrences are strictly bounded in [-2.0, +2.0] with exact dyadic
  ;; coefficients, guaranteeing finite non-NaN IEEE-754 bit-exactness across V8
  ;; and Wasmtime. Pure, zero imports, Wasm 1.0 MVP compliant, idempotent.
  ;; ============================================================================

  ;; Linear memory:
  ;;   0x0000..0x01FF : 64 x i64 deterministic seed vector (512 B)
  ;;   0x0200..0x03FF : 64 x f64 deterministic seed vector in [-1.0, 1.0] (512 B)
  (memory 1)

  ;; ----------------------------------------------------------------------------
  ;; SplitMix64 mixing helper
  ;; ----------------------------------------------------------------------------
  (func $mix64 (param $acc i64) (param $val i64) (result i64)
    (local $z i64)
    (local.set $z (i64.xor (local.get $acc) (i64.add (local.get $val) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Clamp f64 strictly to [-2.0, +2.0] (guaranteed finite & non-NaN)
  ;; ----------------------------------------------------------------------------
  (func $clamp2 (param $v f64) (result f64)
    (f64.max (f64.const -2.0) (f64.min (f64.const 2.0) (local.get $v)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Call-clobber spill barrier (8 i64 args -> 1 i64 result with internal loop)
  ;; ----------------------------------------------------------------------------
  (func $clobber_i64_8
    (param $a0 i64) (param $a1 i64) (param $a2 i64) (param $a3 i64)
    (param $a4 i64) (param $a5 i64) (param $a6 i64) (param $a7 i64)
    (result i64)
    (local $k i32)
    (local $s i64)
    (local.set $s (i64.const 0x517cc1b727220a95))
    (local.set $k (i32.const 0))
    (loop $L
      (local.set $a0 (i64.xor (i64.rotl (i64.add (local.get $a0) (local.get $a4)) (i64.const 13)) (local.get $a7)))
      (local.set $a1 (i64.xor (i64.rotr (i64.add (local.get $a1) (local.get $a5)) (i64.const 17)) (local.get $a0)))
      (local.set $a2 (i64.xor (i64.rotl (i64.add (local.get $a2) (local.get $a6)) (i64.const 23)) (local.get $a1)))
      (local.set $a3 (i64.xor (i64.rotr (i64.add (local.get $a3) (local.get $a7)) (i64.const 29)) (local.get $a2)))
      (local.set $a4 (i64.mul (i64.xor (local.get $a4) (local.get $a3)) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $a5 (i64.add (i64.rotl (local.get $a5) (i64.const 7)) (local.get $a4)))
      (local.set $a6 (i64.xor (i64.rotr (local.get $a6) (i64.const 11)) (local.get $a5)))
      (local.set $a7 (i64.add (local.get $a7) (i64.xor (local.get $a6) (local.get $s))))
      (local.set $s (i64.xor (local.get $s) (local.get $a7)))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $k) (i32.const 4)))
    )
    (i64.xor
      (i64.xor (i64.add (local.get $a0) (local.get $a1)) (i64.add (local.get $a2) (local.get $a3)))
      (i64.xor (i64.add (local.get $a4) (local.get $a5)) (i64.add (local.get $a6) (local.get $a7)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Call-clobber spill barrier (8 f64 args -> 1 bounded f64 result)
  ;; ----------------------------------------------------------------------------
  (func $clobber_f64_8
    (param $a0 f64) (param $a1 f64) (param $a2 f64) (param $a3 f64)
    (param $a4 f64) (param $a5 f64) (param $a6 f64) (param $a7 f64)
    (result f64)
    (local $k i32)
    (local.set $k (i32.const 0))
    (loop $L
      (local.set $a0 (call $clamp2 (f64.add (f64.mul (local.get $a0) (f64.const 0.5)) (f64.mul (local.get $a4) (f64.const 0.25)))))
      (local.set $a1 (call $clamp2 (f64.sub (f64.mul (local.get $a1) (f64.const 0.5)) (f64.mul (local.get $a5) (f64.const 0.25)))))
      (local.set $a2 (call $clamp2 (f64.add (f64.mul (local.get $a2) (f64.const 0.5)) (f64.mul (local.get $a6) (f64.const 0.25)))))
      (local.set $a3 (call $clamp2 (f64.sub (f64.mul (local.get $a3) (f64.const 0.5)) (f64.mul (local.get $a7) (f64.const 0.25)))))
      (local.set $a4 (call $clamp2 (f64.add (local.get $a0) (f64.mul (local.get $a1) (f64.const 0.125)))))
      (local.set $a5 (call $clamp2 (f64.sub (local.get $a2) (f64.mul (local.get $a3) (f64.const 0.125)))))
      (local.set $a6 (call $clamp2 (f64.mul (local.get $a4) (local.get $a5))))
      (local.set $a7 (call $clamp2 (f64.add (local.get $a6) (f64.mul (local.get $a7) (f64.const 0.5)))))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $k) (i32.const 4)))
    )
    (call $clamp2
      (f64.mul
        (f64.add
          (f64.add (f64.add (local.get $a0) (local.get $a1)) (f64.add (local.get $a2) (local.get $a3)))
          (f64.add (f64.add (local.get $a4) (local.get $a5)) (f64.add (local.get $a6) (local.get $a7)))
        )
        (f64.const 0.125)
      )
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Deterministically initialize 64 i64 seeds (0x0000) and 64 f64 seeds (0x0200)
  ;; ----------------------------------------------------------------------------
  (func $init_seeds (param $base_seed i64)
    (local $i i32)
    (local $s i64)
    (local $f f64)
    (local.set $s (local.get $base_seed))
    (local.set $i (i32.const 0))
    (loop $L
      (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (local.get $i))))
      (i64.store (i32.shl (local.get $i) (i32.const 3)) (local.get $s))
      ;; Map low 16 bits to exact dyadic rational in [-1.0, +1.0)
      (local.set $f
        (f64.sub
          (f64.mul (f64.convert_i64_u (i64.and (local.get $s) (i64.const 65535))) (f64.const 0.000030517578125))
          (f64.const 1.0)
        )
      )
      (f64.store (i32.add (i32.const 0x0200) (i32.shl (local.get $i) (i32.const 3))) (local.get $f))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $i) (i32.const 64)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; KERNEL 1: 32 live i64 + 32 live f64 = 64 simultaneous live 64-bit locals
  ;; across 3-level nested loops (32 x 16 x 8 = 4096 inner updates), deep
  ;; local.tee webs, if/else CFG diamonds, and call-clobber spill barriers.
  ;; ----------------------------------------------------------------------------
  (func $kernel_dual_file_64 (result i64)
    ;; 32 live i64 locals
    (local $i0 i64)  (local $i1 i64)  (local $i2 i64)  (local $i3 i64)
    (local $i4 i64)  (local $i5 i64)  (local $i6 i64)  (local $i7 i64)
    (local $i8 i64)  (local $i9 i64)  (local $i10 i64) (local $i11 i64)
    (local $i12 i64) (local $i13 i64) (local $i14 i64) (local $i15 i64)
    (local $i16 i64) (local $i17 i64) (local $i18 i64) (local $i19 i64)
    (local $i20 i64) (local $i21 i64) (local $i22 i64) (local $i23 i64)
    (local $i24 i64) (local $i25 i64) (local $i26 i64) (local $i27 i64)
    (local $i28 i64) (local $i29 i64) (local $i30 i64) (local $i31 i64)

    ;; 32 live f64 locals
    (local $f0 f64)  (local $f1 f64)  (local $f2 f64)  (local $f3 f64)
    (local $f4 f64)  (local $f5 f64)  (local $f6 f64)  (local $f7 f64)
    (local $f8 f64)  (local $f9 f64)  (local $f10 f64) (local $f11 f64)
    (local $f12 f64) (local $f13 f64) (local $f14 f64) (local $f15 f64)
    (local $f16 f64) (local $f17 f64) (local $f18 f64) (local $f19 f64)
    (local $f20 f64) (local $f21 f64) (local $f22 f64) (local $f23 f64)
    (local $f24 f64) (local $f25 f64) (local $f26 f64) (local $f27 f64)
    (local $f28 f64) (local $f29 f64) (local $f30 f64) (local $f31 f64)

    ;; Loop counters & scratch
    (local $outer i32)
    (local $mid i32)
    (local $inner i32)
    (local $acc i64)

    ;; Load all 32 i64 locals from 0x0000
    (local.set $i0  (i64.load offset=0   (i32.const 0))) (local.set $i1  (i64.load offset=8   (i32.const 0)))
    (local.set $i2  (i64.load offset=16  (i32.const 0))) (local.set $i3  (i64.load offset=24  (i32.const 0)))
    (local.set $i4  (i64.load offset=32  (i32.const 0))) (local.set $i5  (i64.load offset=40  (i32.const 0)))
    (local.set $i6  (i64.load offset=48  (i32.const 0))) (local.set $i7  (i64.load offset=56  (i32.const 0)))
    (local.set $i8  (i64.load offset=64  (i32.const 0))) (local.set $i9  (i64.load offset=72  (i32.const 0)))
    (local.set $i10 (i64.load offset=80  (i32.const 0))) (local.set $i11 (i64.load offset=88  (i32.const 0)))
    (local.set $i12 (i64.load offset=96  (i32.const 0))) (local.set $i13 (i64.load offset=104 (i32.const 0)))
    (local.set $i14 (i64.load offset=112 (i32.const 0))) (local.set $i15 (i64.load offset=120 (i32.const 0)))
    (local.set $i16 (i64.load offset=128 (i32.const 0))) (local.set $i17 (i64.load offset=136 (i32.const 0)))
    (local.set $i18 (i64.load offset=144 (i32.const 0))) (local.set $i19 (i64.load offset=152 (i32.const 0)))
    (local.set $i20 (i64.load offset=160 (i32.const 0))) (local.set $i21 (i64.load offset=168 (i32.const 0)))
    (local.set $i22 (i64.load offset=176 (i32.const 0))) (local.set $i23 (i64.load offset=184 (i32.const 0)))
    (local.set $i24 (i64.load offset=192 (i32.const 0))) (local.set $i25 (i64.load offset=200 (i32.const 0)))
    (local.set $i26 (i64.load offset=208 (i32.const 0))) (local.set $i27 (i64.load offset=216 (i32.const 0)))
    (local.set $i28 (i64.load offset=224 (i32.const 0))) (local.set $i29 (i64.load offset=232 (i32.const 0)))
    (local.set $i30 (i64.load offset=240 (i32.const 0))) (local.set $i31 (i64.load offset=248 (i32.const 0)))

    ;; Load all 32 f64 locals from 0x0200
    (local.set $f0  (f64.load offset=512 (i32.const 0))) (local.set $f1  (f64.load offset=520 (i32.const 0)))
    (local.set $f2  (f64.load offset=528 (i32.const 0))) (local.set $f3  (f64.load offset=536 (i32.const 0)))
    (local.set $f4  (f64.load offset=544 (i32.const 0))) (local.set $f5  (f64.load offset=552 (i32.const 0)))
    (local.set $f6  (f64.load offset=560 (i32.const 0))) (local.set $f7  (f64.load offset=568 (i32.const 0)))
    (local.set $f8  (f64.load offset=576 (i32.const 0))) (local.set $f9  (f64.load offset=584 (i32.const 0)))
    (local.set $f10 (f64.load offset=592 (i32.const 0))) (local.set $f11 (f64.load offset=600 (i32.const 0)))
    (local.set $f12 (f64.load offset=608 (i32.const 0))) (local.set $f13 (f64.load offset=616 (i32.const 0)))
    (local.set $f14 (f64.load offset=624 (i32.const 0))) (local.set $f15 (f64.load offset=632 (i32.const 0)))
    (local.set $f16 (f64.load offset=640 (i32.const 0))) (local.set $f17 (f64.load offset=648 (i32.const 0)))
    (local.set $f18 (f64.load offset=656 (i32.const 0))) (local.set $f19 (f64.load offset=664 (i32.const 0)))
    (local.set $f20 (f64.load offset=672 (i32.const 0))) (local.set $f21 (f64.load offset=680 (i32.const 0)))
    (local.set $f22 (f64.load offset=688 (i32.const 0))) (local.set $f23 (f64.load offset=696 (i32.const 0)))
    (local.set $f24 (f64.load offset=704 (i32.const 0))) (local.set $f25 (f64.load offset=712 (i32.const 0)))
    (local.set $f26 (f64.load offset=720 (i32.const 0))) (local.set $f27 (f64.load offset=728 (i32.const 0)))
    (local.set $f28 (f64.load offset=736 (i32.const 0))) (local.set $f29 (f64.load offset=744 (i32.const 0)))
    (local.set $f30 (f64.load offset=752 (i32.const 0))) (local.set $f31 (f64.load offset=760 (i32.const 0)))

    (local.set $outer (i32.const 0))
    (loop $L_outer
      (local.set $mid (i32.const 0))
      (loop $L_mid
        (local.set $inner (i32.const 0))
        (loop $L_inner
          ;; ---- 32-value i64 ARX local.tee web (long-distance interference) ----
          (local.set $i0  (i64.xor (i64.rotl (local.tee $i1  (i64.add (local.get $i1)  (i64.xor (local.get $i13) (local.get $i27)))) (i64.const 7))  (local.get $i0)))
          (local.set $i2  (i64.xor (i64.rotr (local.tee $i3  (i64.add (local.get $i3)  (i64.xor (local.get $i15) (local.get $i29)))) (i64.const 11)) (local.get $i2)))
          (local.set $i4  (i64.xor (i64.rotl (local.tee $i5  (i64.add (local.get $i5)  (i64.xor (local.get $i17) (local.get $i31)))) (i64.const 13)) (local.get $i4)))
          (local.set $i6  (i64.xor (i64.rotr (local.tee $i7  (i64.add (local.get $i7)  (i64.xor (local.get $i19) (local.get $i1))))  (i64.const 17)) (local.get $i6)))
          (local.set $i8  (i64.xor (i64.rotl (local.tee $i9  (i64.add (local.get $i9)  (i64.xor (local.get $i21) (local.get $i3))))  (i64.const 19)) (local.get $i8)))
          (local.set $i10 (i64.xor (i64.rotr (local.tee $i11 (i64.add (local.get $i11) (i64.xor (local.get $i23) (local.get $i5))))  (i64.const 23)) (local.get $i10)))
          (local.set $i12 (i64.xor (i64.rotl (local.tee $i13 (i64.add (local.get $i13) (i64.xor (local.get $i25) (local.get $i7))))  (i64.const 29)) (local.get $i12)))
          (local.set $i14 (i64.xor (i64.rotr (local.tee $i15 (i64.add (local.get $i15) (i64.xor (local.get $i27) (local.get $i9))))  (i64.const 31)) (local.get $i14)))

          (local.set $i16 (i64.xor (i64.rotl (local.tee $i17 (i64.add (local.get $i17) (i64.xor (local.get $i29) (local.get $i11)))) (i64.const 5))  (local.get $i16)))
          (local.set $i18 (i64.xor (i64.rotr (local.tee $i19 (i64.add (local.get $i19) (i64.xor (local.get $i31) (local.get $i13)))) (i64.const 9))  (local.get $i18)))
          (local.set $i20 (i64.xor (i64.rotl (local.tee $i21 (i64.add (local.get $i21) (i64.xor (local.get $i0)  (local.get $i15)))) (i64.const 15)) (local.get $i20)))
          (local.set $i22 (i64.xor (i64.rotr (local.tee $i23 (i64.add (local.get $i23) (i64.xor (local.get $i2)  (local.get $i17)))) (i64.const 21)) (local.get $i22)))
          (local.set $i24 (i64.xor (i64.rotl (local.tee $i25 (i64.add (local.get $i25) (i64.xor (local.get $i4)  (local.get $i19)))) (i64.const 25)) (local.get $i24)))
          (local.set $i26 (i64.xor (i64.rotr (local.tee $i27 (i64.add (local.get $i27) (i64.xor (local.get $i6)  (local.get $i21)))) (i64.const 27)) (local.get $i26)))
          (local.set $i28 (i64.xor (i64.rotl (local.tee $i29 (i64.add (local.get $i29) (i64.xor (local.get $i8)  (local.get $i23)))) (i64.const 33)) (local.get $i28)))
          (local.set $i30 (i64.xor (i64.rotr (local.tee $i31 (i64.add (local.get $i31) (i64.xor (local.get $i10) (local.get $i25)))) (i64.const 37)) (local.get $i30)))

          ;; ---- 32-value f64 bounded recurrence local.tee web (all in [-2, +2]) ----
          (local.set $f0  (f64.add (f64.mul (local.get $f0)  (f64.const 0.5)) (f64.mul (local.tee $f1  (f64.sub (f64.mul (local.get $f1)  (f64.const 0.5)) (f64.mul (local.get $f17) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f2  (f64.add (f64.mul (local.get $f2)  (f64.const 0.5)) (f64.mul (local.tee $f3  (f64.add (f64.mul (local.get $f3)  (f64.const 0.5)) (f64.mul (local.get $f19) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f4  (f64.sub (f64.mul (local.get $f4)  (f64.const 0.5)) (f64.mul (local.tee $f5  (f64.sub (f64.mul (local.get $f5)  (f64.const 0.5)) (f64.mul (local.get $f21) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f6  (f64.add (f64.mul (local.get $f6)  (f64.const 0.5)) (f64.mul (local.tee $f7  (f64.add (f64.mul (local.get $f7)  (f64.const 0.5)) (f64.mul (local.get $f23) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f8  (f64.sub (f64.mul (local.get $f8)  (f64.const 0.5)) (f64.mul (local.tee $f9  (f64.sub (f64.mul (local.get $f9)  (f64.const 0.5)) (f64.mul (local.get $f25) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f10 (f64.add (f64.mul (local.get $f10) (f64.const 0.5)) (f64.mul (local.tee $f11 (f64.add (f64.mul (local.get $f11) (f64.const 0.5)) (f64.mul (local.get $f27) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f12 (f64.sub (f64.mul (local.get $f12) (f64.const 0.5)) (f64.mul (local.tee $f13 (f64.sub (f64.mul (local.get $f13) (f64.const 0.5)) (f64.mul (local.get $f29) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f14 (f64.add (f64.mul (local.get $f14) (f64.const 0.5)) (f64.mul (local.tee $f15 (f64.add (f64.mul (local.get $f15) (f64.const 0.5)) (f64.mul (local.get $f31) (f64.const 0.25)))) (f64.const 0.25))))

          (local.set $f16 (f64.sub (f64.mul (local.get $f16) (f64.const 0.5)) (f64.mul (local.tee $f17 (f64.add (f64.mul (local.get $f17) (f64.const 0.5)) (f64.mul (local.get $f0)  (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f18 (f64.add (f64.mul (local.get $f18) (f64.const 0.5)) (f64.mul (local.tee $f19 (f64.sub (f64.mul (local.get $f19) (f64.const 0.5)) (f64.mul (local.get $f2)  (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f20 (f64.sub (f64.mul (local.get $f20) (f64.const 0.5)) (f64.mul (local.tee $f21 (f64.add (f64.mul (local.get $f21) (f64.const 0.5)) (f64.mul (local.get $f4)  (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f22 (f64.add (f64.mul (local.get $f22) (f64.const 0.5)) (f64.mul (local.tee $f23 (f64.sub (f64.mul (local.get $f23) (f64.const 0.5)) (f64.mul (local.get $f6)  (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f24 (f64.sub (f64.mul (local.get $f24) (f64.const 0.5)) (f64.mul (local.tee $f25 (f64.add (f64.mul (local.get $f25) (f64.const 0.5)) (f64.mul (local.get $f8)  (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f26 (f64.add (f64.mul (local.get $f26) (f64.const 0.5)) (f64.mul (local.tee $f27 (f64.sub (f64.mul (local.get $f27) (f64.const 0.5)) (f64.mul (local.get $f10) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f28 (f64.sub (f64.mul (local.get $f28) (f64.const 0.5)) (f64.mul (local.tee $f29 (f64.add (f64.mul (local.get $f29) (f64.const 0.5)) (f64.mul (local.get $f12) (f64.const 0.25)))) (f64.const 0.25))))
          (local.set $f30 (f64.add (f64.mul (local.get $f30) (f64.const 0.5)) (f64.mul (local.tee $f31 (f64.sub (f64.mul (local.get $f31) (f64.const 0.5)) (f64.mul (local.get $f14) (f64.const 0.25)))) (f64.const 0.25))))

          ;; Nonlinear cross-products keeping magnitudes <= 1.5
          (local.set $f0  (f64.add (local.get $f0)  (f64.mul (f64.mul (local.get $f16) (local.get $f31)) (f64.const 0.125))))
          (local.set $f8  (f64.sub (local.get $f8)  (f64.mul (f64.mul (local.get $f24) (local.get $f7))  (f64.const 0.125))))
          (local.set $f16 (f64.add (local.get $f16) (f64.mul (f64.mul (local.get $f0)  (local.get $f15)) (f64.const 0.125))))
          (local.set $f24 (f64.sub (local.get $f24) (f64.mul (f64.mul (local.get $f8)  (local.get $f23)) (f64.const 0.125))))

          (local.set $inner (i32.add (local.get $inner) (i32.const 1)))
          (br_if $L_inner (i32.lt_u (local.get $inner) (i32.const 8)))
        )

        ;; ---- CFG diamond: cross-domain int<->float coupling & phi pressure ----
        (if (i32.and (i32.wrap_i64 (local.get $i0)) (i32.const 1))
          (then
            ;; Re-inject bounded energy from i64 -> f64 and f64 bits -> i64
            (local.set $f1  (f64.add (f64.mul (local.get $f1)  (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i2)  (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f5  (f64.sub (f64.mul (local.get $f5)  (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i6)  (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f9  (f64.add (f64.mul (local.get $f9)  (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i10) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f13 (f64.sub (f64.mul (local.get $f13) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i14) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f17 (f64.add (f64.mul (local.get $f17) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i18) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f21 (f64.sub (f64.mul (local.get $f21) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i22) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f25 (f64.add (f64.mul (local.get $f25) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i26) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f29 (f64.sub (f64.mul (local.get $f29) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i30) (i64.const 4095))) (f64.const 0.000244140625))))

            (local.set $i0  (i64.xor (local.get $i0)  (i64.reinterpret_f64 (local.get $f0))))
            (local.set $i4  (i64.add (local.get $i4)  (i64.reinterpret_f64 (local.get $f4))))
            (local.set $i8  (i64.xor (local.get $i8)  (i64.reinterpret_f64 (local.get $f8))))
            (local.set $i12 (i64.add (local.get $i12) (i64.reinterpret_f64 (local.get $f12))))
            (local.set $i16 (i64.xor (local.get $i16) (i64.reinterpret_f64 (local.get $f16))))
            (local.set $i20 (i64.add (local.get $i20) (i64.reinterpret_f64 (local.get $f20))))
            (local.set $i24 (i64.xor (local.get $i24) (i64.reinterpret_f64 (local.get $f24))))
            (local.set $i28 (i64.add (local.get $i28) (i64.reinterpret_f64 (local.get $f28))))
          )
          (else
            (local.set $f3  (f64.sub (f64.mul (local.get $f3)  (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i1)  (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f7  (f64.add (f64.mul (local.get $f7)  (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i5)  (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f11 (f64.sub (f64.mul (local.get $f11) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i9)  (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f15 (f64.add (f64.mul (local.get $f15) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i13) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f19 (f64.sub (f64.mul (local.get $f19) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i17) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f23 (f64.add (f64.mul (local.get $f23) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i21) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f27 (f64.sub (f64.mul (local.get $f27) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i25) (i64.const 4095))) (f64.const 0.000244140625))))
            (local.set $f31 (f64.add (f64.mul (local.get $f31) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $i29) (i64.const 4095))) (f64.const 0.000244140625))))

            (local.set $i2  (i64.xor (local.get $i2)  (i64.reinterpret_f64 (local.get $f3))))
            (local.set $i6  (i64.add (local.get $i6)  (i64.reinterpret_f64 (local.get $f7))))
            (local.set $i10 (i64.xor (local.get $i10) (i64.reinterpret_f64 (local.get $f11))))
            (local.set $i14 (i64.add (local.get $i14) (i64.reinterpret_f64 (local.get $f15))))
            (local.set $i18 (i64.xor (local.get $i18) (i64.reinterpret_f64 (local.get $f19))))
            (local.set $i22 (i64.add (local.get $i22) (i64.reinterpret_f64 (local.get $f23))))
            (local.set $i26 (i64.xor (local.get $i26) (i64.reinterpret_f64 (local.get $f27))))
            (local.set $i30 (i64.add (local.get $i30) (i64.reinterpret_f64 (local.get $f31))))
          )
        )

        (local.set $mid (i32.add (local.get $mid) (i32.const 1)))
        (br_if $L_mid (i32.lt_u (local.get $mid) (i32.const 16)))
      )

      ;; ---- Call-clobber spill barriers: all 64 locals live across calls! ----
      (local.set $i0 (i64.xor (local.get $i0)
        (call $clobber_i64_8 (local.get $i1) (local.get $i5) (local.get $i9) (local.get $i13)
                             (local.get $i17) (local.get $i21) (local.get $i25) (local.get $i29))))
      (local.set $i16 (i64.add (local.get $i16)
        (call $clobber_i64_8 (local.get $i3) (local.get $i7) (local.get $i11) (local.get $i15)
                             (local.get $i19) (local.get $i23) (local.get $i27) (local.get $i31))))
      (local.set $f0 (call $clamp2 (f64.add (f64.mul (local.get $f0) (f64.const 0.5))
        (call $clobber_f64_8 (local.get $f1) (local.get $f5) (local.get $f9) (local.get $f13)
                             (local.get $f17) (local.get $f21) (local.get $f25) (local.get $f29)))))
      (local.set $f16 (call $clamp2 (f64.sub (f64.mul (local.get $f16) (f64.const 0.5))
        (call $clobber_f64_8 (local.get $f3) (local.get $f7) (local.get $f11) (local.get $f15)
                             (local.get $f19) (local.get $f23) (local.get $f27) (local.get $f31)))))

      (local.set $outer (i32.add (local.get $outer) (i32.const 1)))
      (br_if $L_outer (i32.lt_u (local.get $outer) (i32.const 32)))
    )

    ;; Fold ALL 64 live locals into final checksum (zero dead locals)
    (local.set $acc (i64.const 0x3c6ef372fe94f82b))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i0)  (i64.reinterpret_f64 (local.get $f0)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i1)  (i64.reinterpret_f64 (local.get $f1)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i2)  (i64.reinterpret_f64 (local.get $f2)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i3)  (i64.reinterpret_f64 (local.get $f3)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i4)  (i64.reinterpret_f64 (local.get $f4)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i5)  (i64.reinterpret_f64 (local.get $f5)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i6)  (i64.reinterpret_f64 (local.get $f6)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i7)  (i64.reinterpret_f64 (local.get $f7)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i8)  (i64.reinterpret_f64 (local.get $f8)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i9)  (i64.reinterpret_f64 (local.get $f9)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i10) (i64.reinterpret_f64 (local.get $f10)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i11) (i64.reinterpret_f64 (local.get $f11)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i12) (i64.reinterpret_f64 (local.get $f12)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i13) (i64.reinterpret_f64 (local.get $f13)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i14) (i64.reinterpret_f64 (local.get $f14)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i15) (i64.reinterpret_f64 (local.get $f15)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i16) (i64.reinterpret_f64 (local.get $f16)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i17) (i64.reinterpret_f64 (local.get $f17)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i18) (i64.reinterpret_f64 (local.get $f18)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i19) (i64.reinterpret_f64 (local.get $f19)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i20) (i64.reinterpret_f64 (local.get $f20)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i21) (i64.reinterpret_f64 (local.get $f21)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i22) (i64.reinterpret_f64 (local.get $f22)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i23) (i64.reinterpret_f64 (local.get $f23)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i24) (i64.reinterpret_f64 (local.get $f24)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i25) (i64.reinterpret_f64 (local.get $f25)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i26) (i64.reinterpret_f64 (local.get $f26)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i27) (i64.reinterpret_f64 (local.get $f27)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i28) (i64.reinterpret_f64 (local.get $f28)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i29) (i64.reinterpret_f64 (local.get $f29)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $i30) (i64.reinterpret_f64 (local.get $f30)))))
    (call $mix64 (local.get $acc) (i64.xor (local.get $i31) (i64.reinterpret_f64 (local.get $f31))))
  )

  ;; ----------------------------------------------------------------------------
  ;; KERNEL 2: 48 live i64 + 16 live f64 = 64 simultaneous live values
  ;; across 2-level nested loops (64 x 32 = 2048 steps) with a 4-way br_table
  ;; diamond stressing extreme GPR spill pressure & multi-predecessor SSA phis.
  ;; ----------------------------------------------------------------------------
  (func $kernel_brtable_phi_64 (param $seed_in i64) (result i64)
    ;; 48 live i64 locals (3x x86-64 GPRs, 1.5x ARM64 GPRs!)
    (local $r0 i64)  (local $r1 i64)  (local $r2 i64)  (local $r3 i64)
    (local $r4 i64)  (local $r5 i64)  (local $r6 i64)  (local $r7 i64)
    (local $r8 i64)  (local $r9 i64)  (local $r10 i64) (local $r11 i64)
    (local $r12 i64) (local $r13 i64) (local $r14 i64) (local $r15 i64)
    (local $r16 i64) (local $r17 i64) (local $r18 i64) (local $r19 i64)
    (local $r20 i64) (local $r21 i64) (local $r22 i64) (local $r23 i64)
    (local $r24 i64) (local $r25 i64) (local $r26 i64) (local $r27 i64)
    (local $r28 i64) (local $r29 i64) (local $r30 i64) (local $r31 i64)
    (local $r32 i64) (local $r33 i64) (local $r34 i64) (local $r35 i64)
    (local $r36 i64) (local $r37 i64) (local $r38 i64) (local $r39 i64)
    (local $r40 i64) (local $r41 i64) (local $r42 i64) (local $r43 i64)
    (local $r44 i64) (local $r45 i64) (local $r46 i64) (local $r47 i64)

    ;; 16 live f64 locals
    (local $x0 f64)  (local $x1 f64)  (local $x2 f64)  (local $x3 f64)
    (local $x4 f64)  (local $x5 f64)  (local $x6 f64)  (local $x7 f64)
    (local $x8 f64)  (local $x9 f64)  (local $x10 f64) (local $x11 f64)
    (local $x12 f64) (local $x13 f64) (local $x14 f64) (local $x15 f64)

    (local $outer i32)
    (local $inner i32)
    (local $tag i32)
    (local $acc i64)

    ;; Load 48 i64 locals from 0x0000..0x017F (perturbed by seed_in)
    (local.set $r0  (i64.xor (i64.load offset=0   (i32.const 0)) (local.get $seed_in)))
    (local.set $r1  (i64.load offset=8   (i32.const 0))) (local.set $r2  (i64.load offset=16  (i32.const 0)))
    (local.set $r3  (i64.load offset=24  (i32.const 0))) (local.set $r4  (i64.load offset=32  (i32.const 0)))
    (local.set $r5  (i64.load offset=40  (i32.const 0))) (local.set $r6  (i64.load offset=48  (i32.const 0)))
    (local.set $r7  (i64.load offset=56  (i32.const 0))) (local.set $r8  (i64.load offset=64  (i32.const 0)))
    (local.set $r9  (i64.load offset=72  (i32.const 0))) (local.set $r10 (i64.load offset=80  (i32.const 0)))
    (local.set $r11 (i64.load offset=88  (i32.const 0))) (local.set $r12 (i64.load offset=96  (i32.const 0)))
    (local.set $r13 (i64.load offset=104 (i32.const 0))) (local.set $r14 (i64.load offset=112 (i32.const 0)))
    (local.set $r15 (i64.load offset=120 (i32.const 0))) (local.set $r16 (i64.load offset=128 (i32.const 0)))
    (local.set $r17 (i64.load offset=136 (i32.const 0))) (local.set $r18 (i64.load offset=144 (i32.const 0)))
    (local.set $r19 (i64.load offset=152 (i32.const 0))) (local.set $r20 (i64.load offset=160 (i32.const 0)))
    (local.set $r21 (i64.load offset=168 (i32.const 0))) (local.set $r22 (i64.load offset=176 (i32.const 0)))
    (local.set $r23 (i64.load offset=184 (i32.const 0))) (local.set $r24 (i64.load offset=192 (i32.const 0)))
    (local.set $r25 (i64.load offset=200 (i32.const 0))) (local.set $r26 (i64.load offset=208 (i32.const 0)))
    (local.set $r27 (i64.load offset=216 (i32.const 0))) (local.set $r28 (i64.load offset=224 (i32.const 0)))
    (local.set $r29 (i64.load offset=232 (i32.const 0))) (local.set $r30 (i64.load offset=240 (i32.const 0)))
    (local.set $r31 (i64.load offset=248 (i32.const 0))) (local.set $r32 (i64.load offset=256 (i32.const 0)))
    (local.set $r33 (i64.load offset=264 (i32.const 0))) (local.set $r34 (i64.load offset=272 (i32.const 0)))
    (local.set $r35 (i64.load offset=280 (i32.const 0))) (local.set $r36 (i64.load offset=288 (i32.const 0)))
    (local.set $r37 (i64.load offset=296 (i32.const 0))) (local.set $r38 (i64.load offset=304 (i32.const 0)))
    (local.set $r39 (i64.load offset=312 (i32.const 0))) (local.set $r40 (i64.load offset=320 (i32.const 0)))
    (local.set $r41 (i64.load offset=328 (i32.const 0))) (local.set $r42 (i64.load offset=336 (i32.const 0)))
    (local.set $r43 (i64.load offset=344 (i32.const 0))) (local.set $r44 (i64.load offset=352 (i32.const 0)))
    (local.set $r45 (i64.load offset=360 (i32.const 0))) (local.set $r46 (i64.load offset=368 (i32.const 0)))
    (local.set $r47 (i64.load offset=376 (i32.const 0)))

    ;; Load 16 f64 locals from 0x0200..0x027F
    (local.set $x0  (f64.load offset=512 (i32.const 0))) (local.set $x1  (f64.load offset=520 (i32.const 0)))
    (local.set $x2  (f64.load offset=528 (i32.const 0))) (local.set $x3  (f64.load offset=536 (i32.const 0)))
    (local.set $x4  (f64.load offset=544 (i32.const 0))) (local.set $x5  (f64.load offset=552 (i32.const 0)))
    (local.set $x6  (f64.load offset=560 (i32.const 0))) (local.set $x7  (f64.load offset=568 (i32.const 0)))
    (local.set $x8  (f64.load offset=576 (i32.const 0))) (local.set $x9  (f64.load offset=584 (i32.const 0)))
    (local.set $x10 (f64.load offset=592 (i32.const 0))) (local.set $x11 (f64.load offset=600 (i32.const 0)))
    (local.set $x12 (f64.load offset=608 (i32.const 0))) (local.set $x13 (f64.load offset=616 (i32.const 0)))
    (local.set $x14 (f64.load offset=624 (i32.const 0))) (local.set $x15 (f64.load offset=632 (i32.const 0)))

    (local.set $outer (i32.const 0))
    (loop $L_outer
      (local.set $inner (i32.const 0))
      (loop $L_inner
        (local.set $tag (i32.and (i32.wrap_i64 (i64.xor (local.get $r0) (local.get $r24))) (i32.const 3)))

        ;; 4-way br_table CFG diamond modifying all 48 i64 + 16 f64 values differently per arm
        (block $join
          (block $c3
            (block $c2
              (block $c1
                (block $c0
                  (br_table $c0 $c1 $c2 $c3 (local.get $tag))
                )
                ;; Arm 0: stride-13 butterfly on r0..r23, coupling r24..r47
                (local.set $r0  (i64.xor (i64.rotl (local.tee $r12 (i64.add (local.get $r12) (local.get $r35))) (i64.const 7))  (local.get $r0)))
                (local.set $r1  (i64.xor (i64.rotr (local.tee $r13 (i64.add (local.get $r13) (local.get $r36))) (i64.const 11)) (local.get $r1)))
                (local.set $r2  (i64.xor (i64.rotl (local.tee $r14 (i64.add (local.get $r14) (local.get $r37))) (i64.const 13)) (local.get $r2)))
                (local.set $r3  (i64.xor (i64.rotr (local.tee $r15 (i64.add (local.get $r15) (local.get $r38))) (i64.const 17)) (local.get $r3)))
                (local.set $r4  (i64.xor (i64.rotl (local.tee $r16 (i64.add (local.get $r16) (local.get $r39))) (i64.const 19)) (local.get $r4)))
                (local.set $r5  (i64.xor (i64.rotr (local.tee $r17 (i64.add (local.get $r17) (local.get $r40))) (i64.const 23)) (local.get $r5)))
                (local.set $r6  (i64.xor (i64.rotl (local.tee $r18 (i64.add (local.get $r18) (local.get $r41))) (i64.const 29)) (local.get $r6)))
                (local.set $r7  (i64.xor (i64.rotr (local.tee $r19 (i64.add (local.get $r19) (local.get $r42))) (i64.const 31)) (local.get $r7)))
                (local.set $r8  (i64.xor (i64.rotl (local.tee $r20 (i64.add (local.get $r20) (local.get $r43))) (i64.const 5))  (local.get $r8)))
                (local.set $r9  (i64.xor (i64.rotr (local.tee $r21 (i64.add (local.get $r21) (local.get $r44))) (i64.const 9))  (local.get $r9)))
                (local.set $r10 (i64.xor (i64.rotl (local.tee $r22 (i64.add (local.get $r22) (local.get $r45))) (i64.const 15)) (local.get $r10)))
                (local.set $r11 (i64.xor (i64.rotr (local.tee $r23 (i64.add (local.get $r23) (local.get $r46))) (i64.const 21)) (local.get $r11)))
                (local.set $x0  (f64.add (f64.mul (local.get $x0) (f64.const 0.5)) (f64.mul (local.tee $x8  (f64.sub (f64.mul (local.get $x8)  (f64.const 0.5)) (f64.mul (local.get $x4)  (f64.const 0.25)))) (f64.const 0.25))))
                (local.set $x1  (f64.sub (f64.mul (local.get $x1) (f64.const 0.5)) (f64.mul (local.tee $x9  (f64.add (f64.mul (local.get $x9)  (f64.const 0.5)) (f64.mul (local.get $x5)  (f64.const 0.25)))) (f64.const 0.25))))
                (local.set $x2  (f64.add (f64.mul (local.get $x2) (f64.const 0.5)) (f64.mul (local.tee $x10 (f64.sub (f64.mul (local.get $x10) (f64.const 0.5)) (f64.mul (local.get $x6)  (f64.const 0.25)))) (f64.const 0.25))))
                (local.set $x3  (f64.sub (f64.mul (local.get $x3) (f64.const 0.5)) (f64.mul (local.tee $x11 (f64.add (f64.mul (local.get $x11) (f64.const 0.5)) (f64.mul (local.get $x7)  (f64.const 0.25)))) (f64.const 0.25))))
                (br $join)
              )
              ;; Arm 1: stride-17 butterfly on r24..r47, coupling r0..r23
              (local.set $r24 (i64.xor (i64.rotl (local.tee $r36 (i64.add (local.get $r36) (local.get $r11))) (i64.const 3))  (local.get $r24)))
              (local.set $r25 (i64.xor (i64.rotr (local.tee $r37 (i64.add (local.get $r37) (local.get $r12))) (i64.const 8))  (local.get $r25)))
              (local.set $r26 (i64.xor (i64.rotl (local.tee $r38 (i64.add (local.get $r38) (local.get $r13))) (i64.const 14)) (local.get $r26)))
              (local.set $r27 (i64.xor (i64.rotr (local.tee $r39 (i64.add (local.get $r39) (local.get $r14))) (i64.const 18)) (local.get $r27)))
              (local.set $r28 (i64.xor (i64.rotl (local.tee $r40 (i64.add (local.get $r40) (local.get $r15))) (i64.const 22)) (local.get $r28)))
              (local.set $r29 (i64.xor (i64.rotr (local.tee $r41 (i64.add (local.get $r41) (local.get $r16))) (i64.const 26)) (local.get $r29)))
              (local.set $r30 (i64.xor (i64.rotl (local.tee $r42 (i64.add (local.get $r42) (local.get $r17))) (i64.const 30)) (local.get $r30)))
              (local.set $r31 (i64.xor (i64.rotr (local.tee $r43 (i64.add (local.get $r43) (local.get $r18))) (i64.const 34)) (local.get $r31)))
              (local.set $r32 (i64.xor (i64.rotl (local.tee $r44 (i64.add (local.get $r44) (local.get $r19))) (i64.const 38)) (local.get $r32)))
              (local.set $r33 (i64.xor (i64.rotr (local.tee $r45 (i64.add (local.get $r45) (local.get $r20))) (i64.const 42)) (local.get $r33)))
              (local.set $r34 (i64.xor (i64.rotl (local.tee $r46 (i64.add (local.get $r46) (local.get $r21))) (i64.const 46)) (local.get $r34)))
              (local.set $r35 (i64.xor (i64.rotr (local.tee $r47 (i64.add (local.get $r47) (local.get $r22))) (i64.const 50)) (local.get $r35)))
              (local.set $x4  (f64.add (f64.mul (local.get $x4) (f64.const 0.5)) (f64.mul (local.tee $x12 (f64.sub (f64.mul (local.get $x12) (f64.const 0.5)) (f64.mul (local.get $x0)  (f64.const 0.25)))) (f64.const 0.25))))
              (local.set $x5  (f64.sub (f64.mul (local.get $x5) (f64.const 0.5)) (f64.mul (local.tee $x13 (f64.add (f64.mul (local.get $x13) (f64.const 0.5)) (f64.mul (local.get $x1)  (f64.const 0.25)))) (f64.const 0.25))))
              (local.set $x6  (f64.add (f64.mul (local.get $x6) (f64.const 0.5)) (f64.mul (local.tee $x14 (f64.sub (f64.mul (local.get $x14) (f64.const 0.5)) (f64.mul (local.get $x2)  (f64.const 0.25)))) (f64.const 0.25))))
              (local.set $x7  (f64.sub (f64.mul (local.get $x7) (f64.const 0.5)) (f64.mul (local.tee $x15 (f64.add (f64.mul (local.get $x15) (f64.const 0.5)) (f64.mul (local.get $x3)  (f64.const 0.25)))) (f64.const 0.25))))
              (br $join)
            )
            ;; Arm 2: cross-half XOR-rotl permutation across all 48 i64 locals
            (local.set $r0  (i64.add (local.get $r0)  (i64.xor (local.get $r47) (i64.reinterpret_f64 (local.get $x0)))))
            (local.set $r3  (i64.xor (local.get $r3)  (i64.add (local.get $r44) (i64.reinterpret_f64 (local.get $x1)))))
            (local.set $r6  (i64.add (local.get $r6)  (i64.xor (local.get $r41) (i64.reinterpret_f64 (local.get $x2)))))
            (local.set $r9  (i64.xor (local.get $r9)  (i64.add (local.get $r38) (i64.reinterpret_f64 (local.get $x3)))))
            (local.set $r12 (i64.add (local.get $r12) (i64.xor (local.get $r35) (i64.reinterpret_f64 (local.get $x4)))))
            (local.set $r15 (i64.xor (local.get $r15) (i64.add (local.get $r32) (i64.reinterpret_f64 (local.get $x5)))))
            (local.set $r18 (i64.add (local.get $r18) (i64.xor (local.get $r29) (i64.reinterpret_f64 (local.get $x6)))))
            (local.set $r21 (i64.xor (local.get $r21) (i64.add (local.get $r26) (i64.reinterpret_f64 (local.get $x7)))))
            (local.set $r24 (i64.add (local.get $r24) (i64.xor (local.get $r23) (i64.reinterpret_f64 (local.get $x8)))))
            (local.set $r27 (i64.xor (local.get $r27) (i64.add (local.get $r20) (i64.reinterpret_f64 (local.get $x9)))))
            (local.set $r30 (i64.add (local.get $r30) (i64.xor (local.get $r17) (i64.reinterpret_f64 (local.get $x10)))))
            (local.set $r33 (i64.xor (local.get $r33) (i64.add (local.get $r14) (i64.reinterpret_f64 (local.get $x11)))))
            (local.set $r36 (i64.add (local.get $r36) (i64.xor (local.get $r11) (i64.reinterpret_f64 (local.get $x12)))))
            (local.set $r39 (i64.xor (local.get $r39) (i64.add (local.get $r8)  (i64.reinterpret_f64 (local.get $x13)))))
            (local.set $r42 (i64.add (local.get $r42) (i64.xor (local.get $r5)  (i64.reinterpret_f64 (local.get $x14)))))
            (local.set $r45 (i64.xor (local.get $r45) (i64.add (local.get $r2)  (i64.reinterpret_f64 (local.get $x15)))))
            (br $join)
          )
          ;; Arm 3: prime-stride odd-index local.tee chain + bounded f64 energy injection
          (local.set $r1  (i64.xor (i64.rotl (local.tee $r4  (i64.add (local.get $r4)  (local.get $r47))) (i64.const 11)) (local.get $r1)))
          (local.set $r7  (i64.xor (i64.rotr (local.tee $r10 (i64.add (local.get $r10) (local.get $r41))) (i64.const 17)) (local.get $r7)))
          (local.set $r13 (i64.xor (i64.rotl (local.tee $r16 (i64.add (local.get $r16) (local.get $r35))) (i64.const 23)) (local.get $r13)))
          (local.set $r19 (i64.xor (i64.rotr (local.tee $r22 (i64.add (local.get $r22) (local.get $r29))) (i64.const 29)) (local.get $r19)))
          (local.set $r25 (i64.xor (i64.rotl (local.tee $r28 (i64.add (local.get $r28) (local.get $r23))) (i64.const 31)) (local.get $r25)))
          (local.set $r31 (i64.xor (i64.rotr (local.tee $r34 (i64.add (local.get $r34) (local.get $r17))) (i64.const 37)) (local.get $r31)))
          (local.set $r37 (i64.xor (i64.rotl (local.tee $r40 (i64.add (local.get $r40) (local.get $r11))) (i64.const 41)) (local.get $r37)))
          (local.set $r43 (i64.xor (i64.rotr (local.tee $r46 (i64.add (local.get $r46) (local.get $r5)))  (i64.const 43)) (local.get $r43)))
          (local.set $x8  (f64.add (f64.mul (local.get $x8)  (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $r1)  (i64.const 4095))) (f64.const 0.000244140625))))
          (local.set $x10 (f64.sub (f64.mul (local.get $x10) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $r13) (i64.const 4095))) (f64.const 0.000244140625))))
          (local.set $x12 (f64.add (f64.mul (local.get $x12) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $r25) (i64.const 4095))) (f64.const 0.000244140625))))
          (local.set $x14 (f64.sub (f64.mul (local.get $x14) (f64.const 0.5)) (f64.mul (f64.convert_i64_u (i64.and (local.get $r37) (i64.const 4095))) (f64.const 0.000244140625))))
        )

        ;; Shared post-join rotation keeping r0..r47 fully coupled
        (local.set $r0  (i64.xor (local.get $r0)  (i64.rotl (local.get $r19) (i64.const 1))))
        (local.set $r24 (i64.add (local.get $r24) (i64.rotr (local.get $r43) (i64.const 3))))

        (local.set $inner (i32.add (local.get $inner) (i32.const 1)))
        (br_if $L_inner (i32.lt_u (local.get $inner) (i32.const 32)))
      )

      ;; Call-clobber spill barrier across all 48 i64 + 16 f64 live locals
      (local.set $r0 (i64.xor (local.get $r0)
        (call $clobber_i64_8 (local.get $r6) (local.get $r12) (local.get $r18) (local.get $r24)
                             (local.get $r30) (local.get $r36) (local.get $r42) (local.get $r47))))
      (local.set $x0 (call $clamp2 (f64.add (f64.mul (local.get $x0) (f64.const 0.5))
        (call $clobber_f64_8 (local.get $x1) (local.get $x3) (local.get $x5) (local.get $x7)
                             (local.get $x9) (local.get $x11) (local.get $x13) (local.get $x15)))))

      (local.set $outer (i32.add (local.get $outer) (i32.const 1)))
      (br_if $L_outer (i32.lt_u (local.get $outer) (i32.const 64)))
    )

    ;; Fold ALL 48 i64 + 16 f64 locals into final checksum
    (local.set $acc (local.get $seed_in))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r0)  (i64.xor (local.get $r16) (local.get $r32)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r1)  (i64.xor (local.get $r17) (local.get $r33)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r2)  (i64.xor (local.get $r18) (local.get $r34)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r3)  (i64.xor (local.get $r19) (local.get $r35)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r4)  (i64.xor (local.get $r20) (local.get $r36)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r5)  (i64.xor (local.get $r21) (local.get $r37)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r6)  (i64.xor (local.get $r22) (local.get $r38)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r7)  (i64.xor (local.get $r23) (local.get $r39)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r8)  (i64.xor (local.get $r24) (local.get $r40)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r9)  (i64.xor (local.get $r25) (local.get $r41)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r10) (i64.xor (local.get $r26) (local.get $r42)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r11) (i64.xor (local.get $r27) (local.get $r43)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r12) (i64.xor (local.get $r28) (local.get $r44)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r13) (i64.xor (local.get $r29) (local.get $r45)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r14) (i64.xor (local.get $r30) (local.get $r46)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $r15) (i64.xor (local.get $r31) (local.get $r47)))))

    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.reinterpret_f64 (local.get $x0))  (i64.reinterpret_f64 (local.get $x8)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.reinterpret_f64 (local.get $x1))  (i64.reinterpret_f64 (local.get $x9)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.reinterpret_f64 (local.get $x2))  (i64.reinterpret_f64 (local.get $x10)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.reinterpret_f64 (local.get $x3))  (i64.reinterpret_f64 (local.get $x11)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.reinterpret_f64 (local.get $x4))  (i64.reinterpret_f64 (local.get $x12)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.reinterpret_f64 (local.get $x5))  (i64.reinterpret_f64 (local.get $x13)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (i64.reinterpret_f64 (local.get $x6))  (i64.reinterpret_f64 (local.get $x14)))))
    (call $mix64 (local.get $acc) (i64.xor (i64.reinterpret_f64 (local.get $x7))  (i64.reinterpret_f64 (local.get $x15))))
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $h1 i64)
    (call $init_seeds (i64.const 0xa54ff53a5f1d36f1))
    (local.set $h1 (call $kernel_dual_file_64))
    (call $kernel_brtable_phi_64 (local.get $h1))
  )
)
