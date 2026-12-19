(module
  ;; ==========================================================================
  ;; Procedural PBR Material Shader-Graph Tail-Call VM (Wasm 3.0 WAT)
  ;; Features: tail-call (return_call_indirect / return_call_ref),
  ;;           typed-function-references ((ref $op_fn) table & call_ref),
  ;;           multi-value ((result f32 f32 f32) Vec3 math & VM returns),
  ;;           branch-hinting (@metadata.code.branch_hint).
  ;;
  ;; Executes 3 compiled flattened SSA PBR shader graphs across 64x64 sphere-
  ;; mapped surface samples (12,288 graph evaluations, ~196k tail-call opcodes):
  ;;   Graph 0: Oxidized Copper Patina (fBm + fine noise + ramp + bump + GGX)
  ;;   Graph 1: Veined Carrara Marble  (domain-warped fBm + sine veins + Fresnel)
  ;;   Graph 2: Brushed Titanium/Carbon (anisotropic noise + wave + metallic GGX)
  ;; ==========================================================================

  (type $op_fn (func (param i32 i32) (result f32 f32 f32)))

  (memory (export "memory") 2)

  ;; Memory Map:
  ;;   0x0000 .. 0x03FF : Constant Vec3 pool (64 x 16 B)
  ;;   0x0400 .. 0x07FF : SSA Register File (64 x 16 B: r0..r31)
  ;;                      r0 = world pos, r1 = geom normal, r2 = view dir, r3 = uv
  ;;   0x1000 .. 0x13FF : Compiled SSA Graph 0 (Oxidized Copper Patina)
  ;;   0x1400 .. 0x17FF : Compiled SSA Graph 1 (Veined Carrara Marble)
  ;;   0x1800 .. 0x1BFF : Compiled SSA Graph 2 (Brushed Anisotropic Titanium)

  ;; Typed function-reference dispatch table for 16 SSA shader-graph opcodes
  (table $ops 16 (ref $op_fn) (ref.func $op_halt))
  (elem (table $ops) (i32.const 0) (ref $op_fn)
    (ref.func $op_halt)
    (ref.func $op_const)
    (ref.func $op_scale)
    (ref.func $op_add)
    (ref.func $op_mul)
    (ref.func $op_mix_imm)
    (ref.func $op_mix_reg)
    (ref.func $op_noise3d)
    (ref.func $op_fbm3)
    (ref.func $op_smoothstep)
    (ref.func $op_sin_wave)
    (ref.func $op_color_ramp)
    (ref.func $op_bump_normal)
    (ref.func $op_fresnel)
    (ref.func $op_pbr_shade)
    (ref.func $op_tonemap)
  )

  ;; ==========================================================================
  ;; Low-level Register & Constant Vec3 Load/Store Helpers (Multi-Value!)
  ;; ==========================================================================
  (func $reg_addr (param $base i32) (param $reg i32) (result i32)
    (i32.add (local.get $base) (i32.shl (local.get $reg) (i32.const 4)))
  )

  (func $load_vec3 (param $addr i32) (result f32 f32 f32)
    (f32.load (local.get $addr))
    (f32.load (i32.add (local.get $addr) (i32.const 4)))
    (f32.load (i32.add (local.get $addr) (i32.const 8)))
  )

  (func $store_vec3 (param $addr i32) (param $x f32) (param $y f32) (param $z f32)
    (f32.store (local.get $addr) (local.get $x))
    (f32.store (i32.add (local.get $addr) (i32.const 4)) (local.get $y))
    (f32.store (i32.add (local.get $addr) (i32.const 8)) (local.get $z))
  )

  (func $set_const (param $idx i32) (param $x f32) (param $y f32) (param $z f32)
    (call $store_vec3 (i32.shl (local.get $idx) (i32.const 4)) (local.get $x) (local.get $y) (local.get $z))
  )

  (func $emit_ins (param $pc i32) (param $op i32) (param $dst i32) (param $a i32) (param $b i32) (param $c i32) (param $imm f32) (result i32)
    (i32.store (local.get $pc) (local.get $op))
    (i32.store (i32.add (local.get $pc) (i32.const 4)) (local.get $dst))
    (i32.store
      (i32.add (local.get $pc) (i32.const 8))
      (i32.or
        (i32.or (local.get $a) (i32.shl (local.get $b) (i32.const 8)))
        (i32.shl (local.get $c) (i32.const 16))))
    (f32.store (i32.add (local.get $pc) (i32.const 12)) (local.get $imm))
    (i32.add (local.get $pc) (i32.const 16))
  )

  ;; ==========================================================================
  ;; Deterministic Scalar & Multi-Value Vec3 Math Kernels
  ;; ==========================================================================
  (func $clamp01 (param $x f32) (result f32)
    (f32.min (f32.const 1.0) (f32.max (f32.const 0.0) (local.get $x)))
  )

  (func $vec3_norm (param $x f32) (param $y f32) (param $z f32) (result f32 f32 f32)
    (local $len f32)
    (local $inv f32)
    (local.set $len
      (f32.sqrt
        (f32.add
          (f32.add (f32.mul (local.get $x) (local.get $x)) (f32.mul (local.get $y) (local.get $y)))
          (f32.mul (local.get $z) (local.get $z)))))
    (@metadata.code.branch_hint "\00")
    (if (f32.lt (local.get $len) (f32.const 1e-6))
      (then (return (f32.const 0.0) (f32.const 1.0) (f32.const 0.0))))
    (local.set $inv (f32.div (f32.const 1.0) (local.get $len)))
    (f32.mul (local.get $x) (local.get $inv))
    (f32.mul (local.get $y) (local.get $inv))
    (f32.mul (local.get $z) (local.get $inv))
  )

  ;; Deterministic IEEE-754 polynomial sin(x) (zero host imports)
  (func $sin_approx (param $ang f32) (result f32)
    (local $x f32)
    (local $x2 f32)
    (local $k f32)
    (local.set $k (f32.floor (f32.mul (local.get $ang) (f32.const 0.15915494))))
    (local.set $x (f32.sub (local.get $ang) (f32.mul (local.get $k) (f32.const 6.2831853))))
    (if (f32.gt (local.get $x) (f32.const 3.1415927))
      (then (local.set $x (f32.sub (local.get $x) (f32.const 6.2831853)))))
    (if (f32.gt (local.get $x) (f32.const 1.5707963))
      (then (local.set $x (f32.sub (f32.const 3.1415927) (local.get $x))))
      (else
        (if (f32.lt (local.get $x) (f32.const -1.5707963))
          (then (local.set $x (f32.sub (f32.const -3.1415927) (local.get $x)))))))
    (local.set $x2 (f32.mul (local.get $x) (local.get $x)))
    ;; x * (1 - x^2/6 + x^4/120 - x^6/5040)
    (f32.mul
      (local.get $x)
      (f32.add
        (f32.const 1.0)
        (f32.mul
          (local.get $x2)
          (f32.add
            (f32.const -0.16666667)
            (f32.mul
              (local.get $x2)
              (f32.add
                (f32.const 0.008333334)
                (f32.mul (local.get $x2) (f32.const -0.0001984127))))))))
  )

  ;; Integer 3D lattice hash -> [0, 1]
  (func $hash3 (param $ix i32) (param $iy i32) (param $iz i32) (result f32)
    (local $h i32)
    (local.set $h
      (i32.xor
        (i32.xor
          (i32.mul (local.get $ix) (i32.const 374761393))
          (i32.mul (local.get $iy) (i32.const 668265263)))
        (i32.mul (local.get $iz) (i32.const 2147483647))))
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 13))) (i32.const 1274126177)))
    (local.set $h (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 16))))
    (f32.mul (f32.convert_i32_u (i32.and (local.get $h) (i32.const 0x00ffffff))) (f32.const 5.9604645e-8))
  )

  ;; Smooth 3D value noise with cubic Hermite interpolation
  (func $noise3d_scalar (param $x f32) (param $y f32) (param $z f32) (result f32)
    (local $fx f32) (local $fy f32) (local $fz f32)
    (local $ix i32) (local $iy i32) (local $iz i32)
    (local $ux f32) (local $uy f32) (local $uz f32)
    (local $n000 f32) (local $n100 f32) (local $n010 f32) (local $n110 f32)
    (local $n001 f32) (local $n101 f32) (local $n011 f32) (local $n111 f32)
    (local $nx00 f32) (local $nx10 f32) (local $nx01 f32) (local $nx11 f32)
    (local $nxy0 f32) (local $nxy1 f32)

    (local.set $fx (f32.floor (local.get $x)))
    (local.set $fy (f32.floor (local.get $y)))
    (local.set $fz (f32.floor (local.get $z)))
    (local.set $ix (i32.trunc_f32_s (local.get $fx)))
    (local.set $iy (i32.trunc_f32_s (local.get $fy)))
    (local.set $iz (i32.trunc_f32_s (local.get $fz)))

    (local.set $ux (f32.sub (local.get $x) (local.get $fx)))
    (local.set $uy (f32.sub (local.get $y) (local.get $fy)))
    (local.set $uz (f32.sub (local.get $z) (local.get $fz)))

    ;; Hermite u*u*(3 - 2*u)
    (local.set $ux (f32.mul (f32.mul (local.get $ux) (local.get $ux)) (f32.sub (f32.const 3.0) (f32.mul (f32.const 2.0) (local.get $ux)))))
    (local.set $uy (f32.mul (f32.mul (local.get $uy) (local.get $uy)) (f32.sub (f32.const 3.0) (f32.mul (f32.const 2.0) (local.get $uy)))))
    (local.set $uz (f32.mul (f32.mul (local.get $uz) (local.get $uz)) (f32.sub (f32.const 3.0) (f32.mul (f32.const 2.0) (local.get $uz)))))

    (local.set $n000 (call $hash3 (local.get $ix) (local.get $iy) (local.get $iz)))
    (local.set $n100 (call $hash3 (i32.add (local.get $ix) (i32.const 1)) (local.get $iy) (local.get $iz)))
    (local.set $n010 (call $hash3 (local.get $ix) (i32.add (local.get $iy) (i32.const 1)) (local.get $iz)))
    (local.set $n110 (call $hash3 (i32.add (local.get $ix) (i32.const 1)) (i32.add (local.get $iy) (i32.const 1)) (local.get $iz)))
    (local.set $n001 (call $hash3 (local.get $ix) (local.get $iy) (i32.add (local.get $iz) (i32.const 1))))
    (local.set $n101 (call $hash3 (i32.add (local.get $ix) (i32.const 1)) (local.get $iy) (i32.add (local.get $iz) (i32.const 1))))
    (local.set $n011 (call $hash3 (local.get $ix) (i32.add (local.get $iy) (i32.const 1)) (i32.add (local.get $iz) (i32.const 1))))
    (local.set $n111 (call $hash3 (i32.add (local.get $ix) (i32.const 1)) (i32.add (local.get $iy) (i32.const 1)) (i32.add (local.get $iz) (i32.const 1))))

    (local.set $nx00 (f32.add (local.get $n000) (f32.mul (local.get $ux) (f32.sub (local.get $n100) (local.get $n000)))))
    (local.set $nx10 (f32.add (local.get $n010) (f32.mul (local.get $ux) (f32.sub (local.get $n110) (local.get $n010)))))
    (local.set $nx01 (f32.add (local.get $n001) (f32.mul (local.get $ux) (f32.sub (local.get $n101) (local.get $n001)))))
    (local.set $nx11 (f32.add (local.get $n011) (f32.mul (local.get $ux) (f32.sub (local.get $n111) (local.get $n011)))))

    (local.set $nxy0 (f32.add (local.get $nx00) (f32.mul (local.get $uy) (f32.sub (local.get $nx10) (local.get $nx00)))))
    (local.set $nxy1 (f32.add (local.get $nx01) (f32.mul (local.get $uy) (f32.sub (local.get $nx11) (local.get $nx01)))))

    (f32.add (local.get $nxy0) (f32.mul (local.get $uz) (f32.sub (local.get $nxy1) (local.get $nxy0))))
  )

  ;; Multi-value Cook-Torrance GGX + Lambert direct lighting from 1 directional light
  (func $shade_light
    (param $nx f32) (param $ny f32) (param $nz f32)
    (param $vx f32) (param $vy f32) (param $vz f32)
    (param $lx f32) (param $ly f32) (param $lz f32)
    (param $ar f32) (param $ag f32) (param $ab f32)
    (param $lr f32) (param $lg f32) (param $lb f32)
    (param $rough f32) (param $metal f32)
    (result f32 f32 f32)
    (local $ndl f32) (local $ndv f32) (local $ndh f32) (local $vdh f32)
    (local $hx f32) (local $hy f32) (local $hz f32)
    (local $a f32) (local $a2 f32) (local $den f32) (local $ndf f32) (local $vis f32)
    (local $omv f32) (local $p5 f32)
    (local $f0r f32) (local $f0g f32) (local $f0b f32)
    (local $fr f32) (local $fg f32) (local $fb f32)
    (local $diff_scale f32) (local $spec_scale f32)

    (local.set $ndl (f32.add (f32.add (f32.mul (local.get $nx) (local.get $lx)) (f32.mul (local.get $ny) (local.get $ly))) (f32.mul (local.get $nz) (local.get $lz))))
    (@metadata.code.branch_hint "\00")
    (if (f32.le (local.get $ndl) (f32.const 1e-4))
      (then (return (f32.const 0.0) (f32.const 0.0) (f32.const 0.0))))

    (local.set $ndv (f32.max (f32.const 1e-3)
      (f32.add (f32.add (f32.mul (local.get $nx) (local.get $vx)) (f32.mul (local.get $ny) (local.get $vy))) (f32.mul (local.get $nz) (local.get $vz)))))

    (call $vec3_norm
      (f32.add (local.get $vx) (local.get $lx))
      (f32.add (local.get $vy) (local.get $ly))
      (f32.add (local.get $vz) (local.get $lz)))
    (local.set $hz) (local.set $hy) (local.set $hx)

    (local.set $ndh (f32.max (f32.const 0.0)
      (f32.add (f32.add (f32.mul (local.get $nx) (local.get $hx)) (f32.mul (local.get $ny) (local.get $hy))) (f32.mul (local.get $nz) (local.get $hz)))))
    (local.set $vdh (call $clamp01
      (f32.add (f32.add (f32.mul (local.get $vx) (local.get $hx)) (f32.mul (local.get $vy) (local.get $hy))) (f32.mul (local.get $vz) (local.get $hz)))))

    (local.set $a (f32.max (f32.const 0.04) (f32.mul (local.get $rough) (local.get $rough))))
    (local.set $a2 (f32.mul (local.get $a) (local.get $a)))
    (local.set $den (f32.add (f32.mul (f32.mul (local.get $ndh) (local.get $ndh)) (f32.sub (local.get $a2) (f32.const 1.0))) (f32.const 1.0)))
    (local.set $ndf (f32.div (local.get $a2) (f32.add (f32.mul (f32.const 3.1415927) (f32.mul (local.get $den) (local.get $den))) (f32.const 1e-5))))

    ;; Smith visibility approximation
    (local.set $vis (f32.div (f32.const 0.5)
      (f32.add
        (f32.add
          (f32.mul (local.get $ndl) (f32.sqrt (f32.add (local.get $a2) (f32.mul (f32.sub (f32.const 1.0) (local.get $a2)) (f32.mul (local.get $ndv) (local.get $ndv))))))
          (f32.mul (local.get $ndv) (f32.sqrt (f32.add (local.get $a2) (f32.mul (f32.sub (f32.const 1.0) (local.get $a2)) (f32.mul (local.get $ndl) (local.get $ndl)))))))
        (f32.const 1e-5))))

    ;; Schlick Fresnel F0 = mix(0.04, albedo, metallic)
    (local.set $f0r (f32.add (f32.const 0.04) (f32.mul (local.get $metal) (f32.sub (local.get $ar) (f32.const 0.04)))))
    (local.set $f0g (f32.add (f32.const 0.04) (f32.mul (local.get $metal) (f32.sub (local.get $ag) (f32.const 0.04)))))
    (local.set $f0b (f32.add (f32.const 0.04) (f32.mul (local.get $metal) (f32.sub (local.get $ab) (f32.const 0.04)))))

    (local.set $omv (f32.sub (f32.const 1.0) (local.get $vdh)))
    (local.set $p5 (f32.mul (f32.mul (f32.mul (local.get $omv) (local.get $omv)) (f32.mul (local.get $omv) (local.get $omv))) (local.get $omv)))
    (local.set $fr (f32.add (local.get $f0r) (f32.mul (f32.sub (f32.const 1.0) (local.get $f0r)) (local.get $p5))))
    (local.set $fg (f32.add (local.get $f0g) (f32.mul (f32.sub (f32.const 1.0) (local.get $f0g)) (local.get $p5))))
    (local.set $fb (f32.add (local.get $f0b) (f32.mul (f32.sub (f32.const 1.0) (local.get $f0b)) (local.get $p5))))

    (local.set $diff_scale (f32.mul (f32.sub (f32.const 1.0) (local.get $metal)) (f32.const 0.31830988)))
    (local.set $spec_scale (f32.mul (local.get $ndf) (local.get $vis)))

    (f32.mul
      (f32.mul (local.get $lr) (local.get $ndl))
      (f32.add
        (f32.mul (f32.mul (f32.sub (f32.const 1.0) (local.get $fr)) (local.get $ar)) (local.get $diff_scale))
        (f32.mul (local.get $fr) (local.get $spec_scale))))
    (f32.mul
      (f32.mul (local.get $lg) (local.get $ndl))
      (f32.add
        (f32.mul (f32.mul (f32.sub (f32.const 1.0) (local.get $fg)) (local.get $ag)) (local.get $diff_scale))
        (f32.mul (local.get $fg) (local.get $spec_scale))))
    (f32.mul
      (f32.mul (local.get $lb) (local.get $ndl))
      (f32.add
        (f32.mul (f32.mul (f32.sub (f32.const 1.0) (local.get $fb)) (local.get $ab)) (local.get $diff_scale))
        (f32.mul (local.get $fb) (local.get $spec_scale))))
  )

  ;; ==========================================================================
  ;; 16 Tail-Call Threaded SSA Shader-Graph Opcode Handlers
  ;; Each handler executes 1 SSA node and jumps to the next opcode via
  ;; Wasm 3.0 `return_call_indirect $ops (type $op_fn)`!
  ;; ==========================================================================

  ;; Opcode 0: HALT -> returns final RGB multi-value from reg[dst]
  (func $op_halt (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.load (i32.add (local.get $pc) (i32.const 4)))))
  )

  ;; Opcode 1: CONST -> reg[dst] = const_pool[srcA]
  (func $op_const (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $srcA i32) (local $next_pc i32)
    (local $x f32) (local $y f32) (local $z f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $srcA (i32.and (i32.load (i32.add (local.get $pc) (i32.const 8))) (i32.const 255)))
    (call $load_vec3 (i32.shl (local.get $srcA) (i32.const 4)))
    (local.set $z) (local.set $y) (local.set $x)
    (call $store_vec3 (call $reg_addr (local.get $reg_base) (local.get $dst)) (local.get $x) (local.get $y) (local.get $z))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 2: SCALE -> reg[dst] = reg[srcA] * imm
  (func $op_scale (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $srcA i32) (local $s f32) (local $next_pc i32)
    (local $x f32) (local $y f32) (local $z f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $srcA (i32.and (i32.load (i32.add (local.get $pc) (i32.const 8))) (i32.const 255)))
    (local.set $s (f32.load (i32.add (local.get $pc) (i32.const 12))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (local.get $srcA)))
    (local.set $z) (local.set $y) (local.set $x)
    (call $store_vec3
      (call $reg_addr (local.get $reg_base) (local.get $dst))
      (f32.mul (local.get $x) (local.get $s))
      (f32.mul (local.get $y) (local.get $s))
      (f32.mul (local.get $z) (local.get $s)))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 3: ADD -> reg[dst] = reg[srcA] + reg[srcB] * imm
  (func $op_add (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $s f32) (local $next_pc i32)
    (local $ax f32) (local $ay f32) (local $az f32)
    (local $bx f32) (local $by f32) (local $bz f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (local.set $s (f32.load (i32.add (local.get $pc) (i32.const 12))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255))))
    (local.set $az) (local.set $ay) (local.set $ax)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255))))
    (local.set $bz) (local.set $by) (local.set $bx)
    (call $store_vec3
      (call $reg_addr (local.get $reg_base) (local.get $dst))
      (f32.add (local.get $ax) (f32.mul (local.get $bx) (local.get $s)))
      (f32.add (local.get $ay) (f32.mul (local.get $by) (local.get $s)))
      (f32.add (local.get $az) (f32.mul (local.get $bz) (local.get $s))))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 4: MUL -> reg[dst] = reg[srcA] * reg[srcB]
  (func $op_mul (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $next_pc i32)
    (local $ax f32) (local $ay f32) (local $az f32)
    (local $bx f32) (local $by f32) (local $bz f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255))))
    (local.set $az) (local.set $ay) (local.set $ax)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255))))
    (local.set $bz) (local.set $by) (local.set $bx)
    (call $store_vec3
      (call $reg_addr (local.get $reg_base) (local.get $dst))
      (f32.mul (local.get $ax) (local.get $bx))
      (f32.mul (local.get $ay) (local.get $by))
      (f32.mul (local.get $az) (local.get $bz)))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 5: MIX_IMM -> reg[dst] = mix(reg[srcA], reg[srcB], imm)
  (func $op_mix_imm (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $t f32) (local $next_pc i32)
    (local $ax f32) (local $ay f32) (local $az f32)
    (local $bx f32) (local $by f32) (local $bz f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (local.set $t (f32.load (i32.add (local.get $pc) (i32.const 12))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255))))
    (local.set $az) (local.set $ay) (local.set $ax)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255))))
    (local.set $bz) (local.set $by) (local.set $bx)
    (call $store_vec3
      (call $reg_addr (local.get $reg_base) (local.get $dst))
      (f32.add (local.get $ax) (f32.mul (local.get $t) (f32.sub (local.get $bx) (local.get $ax))))
      (f32.add (local.get $ay) (f32.mul (local.get $t) (f32.sub (local.get $by) (local.get $ay))))
      (f32.add (local.get $az) (f32.mul (local.get $t) (f32.sub (local.get $bz) (local.get $az)))))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 6: MIX_REG -> reg[dst] = mix(reg[srcA], reg[srcB], reg[srcC].x)
  (func $op_mix_reg (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $t f32) (local $next_pc i32)
    (local $ax f32) (local $ay f32) (local $az f32)
    (local $bx f32) (local $by f32) (local $bz f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255))))
    (local.set $az) (local.set $ay) (local.set $ax)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255))))
    (local.set $bz) (local.set $by) (local.set $bx)
    (local.set $t (call $clamp01 (f32.load (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 16)) (i32.const 255))))))
    (call $store_vec3
      (call $reg_addr (local.get $reg_base) (local.get $dst))
      (f32.add (local.get $ax) (f32.mul (local.get $t) (f32.sub (local.get $bx) (local.get $ax))))
      (f32.add (local.get $ay) (f32.mul (local.get $t) (f32.sub (local.get $by) (local.get $ay))))
      (f32.add (local.get $az) (f32.mul (local.get $t) (f32.sub (local.get $bz) (local.get $az)))))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 7: NOISE3D -> reg[dst] = splat(noise3d(reg[srcA] * imm))
  (func $op_noise3d (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $srcA i32) (local $freq f32) (local $n f32) (local $next_pc i32)
    (local $x f32) (local $y f32) (local $z f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $srcA (i32.and (i32.load (i32.add (local.get $pc) (i32.const 8))) (i32.const 255)))
    (local.set $freq (f32.load (i32.add (local.get $pc) (i32.const 12))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (local.get $srcA)))
    (local.set $z) (local.set $y) (local.set $x)
    (local.set $n (call $noise3d_scalar
      (f32.mul (local.get $x) (local.get $freq))
      (f32.mul (local.get $y) (local.get $freq))
      (f32.mul (local.get $z) (local.get $freq))))
    (call $store_vec3 (call $reg_addr (local.get $reg_base) (local.get $dst)) (local.get $n) (local.get $n) (local.get $n))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 8: FBM3 -> 3-octave Fractal Brownian Motion at reg[srcA] * imm
  (func $op_fbm3 (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $srcA i32) (local $freq f32) (local $amp f32) (local $sum f32)
    (local $oct i32) (local $next_pc i32)
    (local $x f32) (local $y f32) (local $z f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $srcA (i32.and (i32.load (i32.add (local.get $pc) (i32.const 8))) (i32.const 255)))
    (local.set $freq (f32.load (i32.add (local.get $pc) (i32.const 12))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (local.get $srcA)))
    (local.set $z) (local.set $y) (local.set $x)

    (local.set $amp (f32.const 0.5714286))
    (local.set $sum (f32.const 0.0))
    (local.set $oct (i32.const 0))
    (loop $oct_loop
      (local.set $sum
        (f32.add
          (local.get $sum)
          (f32.mul
            (local.get $amp)
            (call $noise3d_scalar
              (f32.mul (local.get $x) (local.get $freq))
              (f32.mul (local.get $y) (local.get $freq))
              (f32.mul (local.get $z) (local.get $freq))))))
      (local.set $freq (f32.mul (local.get $freq) (f32.const 2.03)))
      (local.set $amp (f32.mul (local.get $amp) (f32.const 0.5)))
      (local.set $oct (i32.add (local.get $oct) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $oct_loop (i32.lt_u (local.get $oct) (i32.const 3)))
    )
    (call $store_vec3 (call $reg_addr (local.get $reg_base) (local.get $dst)) (local.get $sum) (local.get $sum) (local.get $sum))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 9: SMOOTHSTEP -> Hermite smoothstep(edge0=const[srcB].x, edge1=const[srcB].y, reg[srcA].x)
  (func $op_smoothstep (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $e0 f32) (local $e1 f32) (local $v f32) (local $t f32) (local $next_pc i32)
    (local $caddr i32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (local.set $v (f32.load (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255)))))
    (local.set $caddr (i32.shl (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255)) (i32.const 4)))
    (local.set $e0 (f32.load (local.get $caddr)))
    (local.set $e1 (f32.load (i32.add (local.get $caddr) (i32.const 4))))
    (local.set $t (call $clamp01 (f32.div (f32.sub (local.get $v) (local.get $e0)) (f32.max (f32.const 1e-5) (f32.sub (local.get $e1) (local.get $e0))))))
    (local.set $t (f32.mul (f32.mul (local.get $t) (local.get $t)) (f32.sub (f32.const 3.0) (f32.mul (f32.const 2.0) (local.get $t)))))
    (call $store_vec3 (call $reg_addr (local.get $reg_base) (local.get $dst)) (local.get $t) (local.get $t) (local.get $t))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 10: SIN_WAVE -> 0.5 + 0.5 * sin((x + 0.7*y + 0.5*z) * imm)
  (func $op_sin_wave (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $srcA i32) (local $freq f32) (local $phase f32) (local $v f32) (local $next_pc i32)
    (local $x f32) (local $y f32) (local $z f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $srcA (i32.and (i32.load (i32.add (local.get $pc) (i32.const 8))) (i32.const 255)))
    (local.set $freq (f32.load (i32.add (local.get $pc) (i32.const 12))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (local.get $srcA)))
    (local.set $z) (local.set $y) (local.set $x)
    (local.set $phase (f32.mul (f32.add (f32.add (local.get $x) (f32.mul (local.get $y) (f32.const 0.7))) (f32.mul (local.get $z) (f32.const 0.5))) (local.get $freq)))
    (local.set $v (f32.add (f32.const 0.5) (f32.mul (f32.const 0.5) (call $sin_approx (local.get $phase)))))
    (call $store_vec3 (call $reg_addr (local.get $reg_base) (local.get $dst)) (local.get $v) (local.get $v) (local.get $v))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 11: COLOR_RAMP -> 3-stop RGB ramp driven by reg[srcA].x across const[srcB..srcB+2]
  (func $op_color_ramp (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $c0 i32) (local $t f32) (local $u f32) (local $next_pc i32)
    (local $r0 f32) (local $g0 f32) (local $b0 f32)
    (local $r1 f32) (local $g1 f32) (local $b1 f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (local.set $t (call $clamp01 (f32.load (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255))))))
    (local.set $c0 (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255)))
    (if (f32.lt (local.get $t) (f32.const 0.5))
      (then
        (local.set $u (f32.mul (local.get $t) (f32.const 2.0)))
        (call $load_vec3 (i32.shl (local.get $c0) (i32.const 4)))
        (local.set $b0) (local.set $g0) (local.set $r0)
        (call $load_vec3 (i32.shl (i32.add (local.get $c0) (i32.const 1)) (i32.const 4)))
        (local.set $b1) (local.set $g1) (local.set $r1))
      (else
        (local.set $u (f32.mul (f32.sub (local.get $t) (f32.const 0.5)) (f32.const 2.0)))
        (call $load_vec3 (i32.shl (i32.add (local.get $c0) (i32.const 1)) (i32.const 4)))
        (local.set $b0) (local.set $g0) (local.set $r0)
        (call $load_vec3 (i32.shl (i32.add (local.get $c0) (i32.const 2)) (i32.const 4)))
        (local.set $b1) (local.set $g1) (local.set $r1)))
    (call $store_vec3
      (call $reg_addr (local.get $reg_base) (local.get $dst))
      (f32.add (local.get $r0) (f32.mul (local.get $u) (f32.sub (local.get $r1) (local.get $r0))))
      (f32.add (local.get $g0) (f32.mul (local.get $u) (f32.sub (local.get $g1) (local.get $g0))))
      (f32.add (local.get $b0) (f32.mul (local.get $u) (f32.sub (local.get $b1) (local.get $b0)))))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 12: BUMP_NORMAL -> finite-difference 3D noise gradient perturbing normal reg[srcB] at pos reg[srcA]
  (func $op_bump_normal (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $strength f32) (local $next_pc i32)
    (local $px f32) (local $py f32) (local $pz f32)
    (local $nx f32) (local $ny f32) (local $nz f32)
    (local $c0 f32) (local $gx f32) (local $gy f32) (local $gz f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (local.set $strength (f32.load (i32.add (local.get $pc) (i32.const 12))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255))))
    (local.set $pz) (local.set $py) (local.set $px)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255))))
    (local.set $nz) (local.set $ny) (local.set $nx)

    ;; Finite difference step eps = 0.04 at frequency 4.5x
    (local.set $px (f32.mul (local.get $px) (f32.const 4.5)))
    (local.set $py (f32.mul (local.get $py) (f32.const 4.5)))
    (local.set $pz (f32.mul (local.get $pz) (f32.const 4.5)))
    (local.set $c0 (call $noise3d_scalar (local.get $px) (local.get $py) (local.get $pz)))
    (local.set $gx (f32.sub (call $noise3d_scalar (f32.add (local.get $px) (f32.const 0.04)) (local.get $py) (local.get $pz)) (local.get $c0)))
    (local.set $gy (f32.sub (call $noise3d_scalar (local.get $px) (f32.add (local.get $py) (f32.const 0.04)) (local.get $pz)) (local.get $c0)))
    (local.set $gz (f32.sub (call $noise3d_scalar (local.get $px) (local.get $py) (f32.add (local.get $pz) (f32.const 0.04))) (local.get $c0)))

    (call $vec3_norm
      (f32.add (local.get $nx) (f32.mul (local.get $gx) (local.get $strength)))
      (f32.add (local.get $ny) (f32.mul (local.get $gy) (local.get $strength)))
      (f32.add (local.get $nz) (f32.mul (local.get $gz) (local.get $strength))))
    (local.set $nz) (local.set $ny) (local.set $nx)

    (call $store_vec3 (call $reg_addr (local.get $reg_base) (local.get $dst)) (local.get $nx) (local.get $ny) (local.get $nz))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 13: FRESNEL -> Schlick grazing Fresnel reflection term (normal=srcA, albedo=srcB, metal=reg[srcC].y)
  (func $op_fresnel (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $boost f32) (local $next_pc i32)
    (local $nx f32) (local $ny f32) (local $nz f32)
    (local $vx f32) (local $vy f32) (local $vz f32)
    (local $ar f32) (local $ag f32) (local $ab f32)
    (local $metal f32) (local $ndv f32) (local $om f32) (local $p5 f32)
    (local $f0r f32) (local $f0g f32) (local $f0b f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (local.set $boost (f32.load (i32.add (local.get $pc) (i32.const 12))))

    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255))))
    (local.set $nz) (local.set $ny) (local.set $nx)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.const 2))) ;; view dir in r2
    (local.set $vz) (local.set $vy) (local.set $vx)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255))))
    (local.set $ab) (local.set $ag) (local.set $ar)
    (local.set $metal (call $clamp01 (f32.load (i32.add (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 16)) (i32.const 255))) (i32.const 4)))))

    (local.set $ndv (call $clamp01
      (f32.add (f32.add (f32.mul (local.get $nx) (local.get $vx)) (f32.mul (local.get $ny) (local.get $vy))) (f32.mul (local.get $nz) (local.get $vz)))))
    (local.set $om (f32.sub (f32.const 1.0) (local.get $ndv)))
    (local.set $p5 (f32.mul (f32.mul (f32.mul (local.get $om) (local.get $om)) (f32.mul (local.get $om) (local.get $om))) (local.get $om)))

    (local.set $f0r (f32.add (f32.const 0.04) (f32.mul (local.get $metal) (f32.sub (local.get $ar) (f32.const 0.04)))))
    (local.set $f0g (f32.add (f32.const 0.04) (f32.mul (local.get $metal) (f32.sub (local.get $ag) (f32.const 0.04)))))
    (local.set $f0b (f32.add (f32.const 0.04) (f32.mul (local.get $metal) (f32.sub (local.get $ab) (f32.const 0.04)))))

    (call $store_vec3
      (call $reg_addr (local.get $reg_base) (local.get $dst))
      (f32.mul (local.get $boost) (f32.add (local.get $f0r) (f32.mul (f32.sub (f32.const 1.0) (local.get $f0r)) (local.get $p5))))
      (f32.mul (local.get $boost) (f32.add (local.get $f0g) (f32.mul (f32.sub (f32.const 1.0) (local.get $f0g)) (local.get $p5))))
      (f32.mul (local.get $boost) (f32.add (local.get $f0b) (f32.mul (f32.sub (f32.const 1.0) (local.get $f0b)) (local.get $p5)))))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 14: PBR_SHADE -> Dual-light Cook-Torrance GGX + hemisphere ambient
  ;; srcA = normal reg, srcB = albedo reg, srcC = (roughness, metallic, ao) reg
  (func $op_pbr_shade (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $packed i32) (local $next_pc i32)
    (local $nx f32) (local $ny f32) (local $nz f32)
    (local $vx f32) (local $vy f32) (local $vz f32)
    (local $ar f32) (local $ag f32) (local $ab f32)
    (local $rough f32) (local $metal f32) (local $ao f32)
    (local $r1 f32) (local $g1 f32) (local $b1 f32)
    (local $r2 f32) (local $g2 f32) (local $b2 f32)
    (local $amb f32)

    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $packed (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (local.get $packed) (i32.const 255))))
    (local.set $nz) (local.set $ny) (local.set $nx)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.const 2)))
    (local.set $vz) (local.set $vy) (local.set $vx)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 8)) (i32.const 255))))
    (local.set $ab) (local.set $ag) (local.set $ar)
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (i32.and (i32.shr_u (local.get $packed) (i32.const 16)) (i32.const 255))))
    (local.set $ao) (local.set $metal) (local.set $rough)

    ;; Key Light 1 (warm sun from upper-right-front, normalized (0.577, 0.707, 0.408))
    (call $shade_light
      (local.get $nx) (local.get $ny) (local.get $nz)
      (local.get $vx) (local.get $vy) (local.get $vz)
      (f32.const 0.57735) (f32.const 0.70711) (f32.const 0.40825)
      (local.get $ar) (local.get $ag) (local.get $ab)
      (f32.const 3.2) (f32.const 2.95) (f32.const 2.55)
      (local.get $rough) (local.get $metal))
    (local.set $b1) (local.set $g1) (local.set $r1)

    ;; Rim Light 2 (cool cyan studio fill from upper-left, normalized (-0.68, 0.52, 0.517))
    (call $shade_light
      (local.get $nx) (local.get $ny) (local.get $nz)
      (local.get $vx) (local.get $vy) (local.get $vz)
      (f32.const -0.680) (f32.const 0.520) (f32.const 0.517)
      (local.get $ar) (local.get $ag) (local.get $ab)
      (f32.const 0.95) (f32.const 1.35) (f32.const 1.85)
      (local.get $rough) (local.get $metal))
    (local.set $b2) (local.set $g2) (local.set $r2)

    ;; Hemisphere ambient bounce
    (local.set $amb (f32.mul (f32.add (f32.const 0.14) (f32.mul (f32.const 0.10) (local.get $ny))) (local.get $ao)))
    (call $store_vec3
      (call $reg_addr (local.get $reg_base) (local.get $dst))
      (f32.add (f32.add (local.get $r1) (local.get $r2)) (f32.mul (local.get $ar) (local.get $amb)))
      (f32.add (f32.add (local.get $g1) (local.get $g2)) (f32.mul (local.get $ag) (local.get $amb)))
      (f32.add (f32.add (local.get $b1) (local.get $b2)) (f32.mul (local.get $ab) (local.get $amb))))

    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Opcode 15: TONEMAP -> ACES Filmic curve + sqrt sRGB gamma approximation
  (func $op_tonemap (type $op_fn) (param $pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $dst i32) (local $srcA i32) (local $next_pc i32)
    (local $r f32) (local $g f32) (local $b f32)
    (local.set $dst (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $srcA (i32.and (i32.load (i32.add (local.get $pc) (i32.const 8))) (i32.const 255)))
    (call $load_vec3 (call $reg_addr (local.get $reg_base) (local.get $srcA)))
    (local.set $b) (local.set $g) (local.set $r)

    ;; ACES filmic x*(2.51*x+0.03)/(x*(2.43*x+0.59)+0.14)
    (local.set $r (f32.sqrt (call $clamp01 (f32.div
      (f32.mul (local.get $r) (f32.add (f32.mul (f32.const 2.51) (local.get $r)) (f32.const 0.03)))
      (f32.add (f32.mul (local.get $r) (f32.add (f32.mul (f32.const 2.43) (local.get $r)) (f32.const 0.59))) (f32.const 0.14))))))
    (local.set $g (f32.sqrt (call $clamp01 (f32.div
      (f32.mul (local.get $g) (f32.add (f32.mul (f32.const 2.51) (local.get $g)) (f32.const 0.03)))
      (f32.add (f32.mul (local.get $g) (f32.add (f32.mul (f32.const 2.43) (local.get $g)) (f32.const 0.59))) (f32.const 0.14))))))
    (local.set $b (f32.sqrt (call $clamp01 (f32.div
      (f32.mul (local.get $b) (f32.add (f32.mul (f32.const 2.51) (local.get $b)) (f32.const 0.03)))
      (f32.add (f32.mul (local.get $b) (f32.add (f32.mul (f32.const 2.43) (local.get $b)) (f32.const 0.59))) (f32.const 0.14))))))

    (call $store_vec3 (call $reg_addr (local.get $reg_base) (local.get $dst)) (local.get $r) (local.get $g) (local.get $b))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 16)))
    (return_call_indirect $ops (type $op_fn) (local.get $next_pc) (local.get $reg_base) (i32.load (local.get $next_pc)))
  )

  ;; Typed function-reference entry trampoline (`return_call_ref`!)
  (func $exec_graph (param $entry_pc i32) (param $reg_base i32) (result f32 f32 f32)
    (local $first_fn (ref $op_fn))
    (local.set $first_fn (table.get $ops (i32.load (local.get $entry_pc))))
    (return_call_ref $op_fn (local.get $entry_pc) (local.get $reg_base) (local.get $first_fn))
  )

  ;; ==========================================================================
  ;; Shader Graph Compiler: Populates Constant Pool & 3 Flattened SSA Programs
  ;; ==========================================================================
  (func $compile_shader_graphs
    (local $pc i32)

    ;; Constant Pool (0x0000..0x03FF)
    ;; Graph 0 (Copper Patina) ramp stops: c0=copper, c1=aged bronze, c2=verdigris patina
    (call $set_const (i32.const 0) (f32.const 0.88) (f32.const 0.46) (f32.const 0.28))
    (call $set_const (i32.const 1) (f32.const 0.42) (f32.const 0.36) (f32.const 0.26))
    (call $set_const (i32.const 2) (f32.const 0.20) (f32.const 0.62) (f32.const 0.54))
    ;; Smoothstep edges: c3=(0.32, 0.70, 0), c4=(0.24, 0.82, 0), c5=(0.35, 0.68, 0)
    (call $set_const (i32.const 3) (f32.const 0.32) (f32.const 0.70) (f32.const 0.0))
    (call $set_const (i32.const 4) (f32.const 0.24) (f32.const 0.82) (f32.const 0.0))
    (call $set_const (i32.const 5) (f32.const 0.35) (f32.const 0.68) (f32.const 0.0))
    ;; PBR params (roughness, metallic, ao):
    (call $set_const (i32.const 6) (f32.const 0.22) (f32.const 0.92) (f32.const 1.0)) ;; bare copper
    (call $set_const (i32.const 7) (f32.const 0.78) (f32.const 0.08) (f32.const 0.85)) ;; oxidized patina
    ;; Graph 1 (Carrara Marble) ramp stops: c8=ivory, c9=slate, c10=charcoal vein
    (call $set_const (i32.const 8)  (f32.const 0.93) (f32.const 0.91) (f32.const 0.87))
    (call $set_const (i32.const 9)  (f32.const 0.68) (f32.const 0.69) (f32.const 0.72))
    (call $set_const (i32.const 10) (f32.const 0.26) (f32.const 0.28) (f32.const 0.32))
    (call $set_const (i32.const 11) (f32.const 0.18) (f32.const 0.02) (f32.const 1.0)) ;; polished marble
    (call $set_const (i32.const 12) (f32.const 0.42) (f32.const 0.02) (f32.const 0.92)) ;; rough vein
    ;; Graph 2 (Brushed Titanium / Carbon) ramp stops: c13=carbon, c14=gunmetal, c15=titanium
    (call $set_const (i32.const 13) (f32.const 0.14) (f32.const 0.15) (f32.const 0.17))
    (call $set_const (i32.const 14) (f32.const 0.45) (f32.const 0.48) (f32.const 0.54))
    (call $set_const (i32.const 15) (f32.const 0.78) (f32.const 0.81) (f32.const 0.86))
    (call $set_const (i32.const 16) (f32.const 1.50) (f32.const 12.0) (f32.const 1.50)) ;; anisotropic scale
    (call $set_const (i32.const 17) (f32.const 0.34) (f32.const 0.86) (f32.const 0.95)) ;; brushed metal
    (call $set_const (i32.const 18) (f32.const 0.52) (f32.const 0.18) (f32.const 0.88)) ;; carbon weave
    (call $set_const (i32.const 19) (f32.const 0.55) (f32.const 0.72) (f32.const 0.95)) ;; sky Fresnel reflection tint

    ;; ---- SSA Program 0 at 0x1000: Oxidized Copper Patina ----
    (local.set $pc (i32.const 0x1000))
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 8)  (i32.const 4)  (i32.const 0)  (i32.const 0)  (i32.const 0) (f32.const 2.4)))  ;; r4 = FBM3(r0 * 2.4)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 7)  (i32.const 5)  (i32.const 0)  (i32.const 0)  (i32.const 0) (f32.const 7.2)))  ;; r5 = NOISE3D(r0 * 7.2)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 5)  (i32.const 6)  (i32.const 4)  (i32.const 5)  (i32.const 0) (f32.const 0.28))) ;; r6 = MIX(r4, r5, 0.28)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 9)  (i32.const 7)  (i32.const 6)  (i32.const 3)  (i32.const 0) (f32.const 0.0)))  ;; r7 = SMOOTHSTEP(r6, c3)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 11) (i32.const 8)  (i32.const 7)  (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r8 = COLOR_RAMP(r7, c0..c2)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 1)  (i32.const 9)  (i32.const 6)  (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r9 = c6 (bare copper params)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 1)  (i32.const 10) (i32.const 7)  (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r10 = c7 (patina params)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 6)  (i32.const 11) (i32.const 9)  (i32.const 10) (i32.const 7) (f32.const 0.0)))  ;; r11 = MIX_REG(r9, r10, r7)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 12) (i32.const 12) (i32.const 0)  (i32.const 1)  (i32.const 0) (f32.const 2.8)))  ;; r12 = BUMP_NORMAL(r0, r1, 2.8)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 13) (i32.const 13) (i32.const 12) (i32.const 8)  (i32.const 11)(f32.const 0.42))) ;; r13 = FRESNEL(r12, r8, r11)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 1)  (i32.const 14) (i32.const 19) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r14 = sky tint
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 4)  (i32.const 15) (i32.const 13) (i32.const 14) (i32.const 0) (f32.const 0.0)))  ;; r15 = fresnel * sky
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 14) (i32.const 16) (i32.const 12) (i32.const 8)  (i32.const 11)(f32.const 0.0)))  ;; r16 = PBR_SHADE(r12, r8, r11)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 3)  (i32.const 17) (i32.const 16) (i32.const 15) (i32.const 0) (f32.const 0.35))) ;; r17 = r16 + 0.35 * r15
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 15) (i32.const 18) (i32.const 17) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r18 = TONEMAP(r17)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 0)  (i32.const 18) (i32.const 0)  (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; HALT(r18)

    ;; ---- SSA Program 1 at 0x1400: Veined Carrara Marble ----
    (local.set $pc (i32.const 0x1400))
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 8)  (i32.const 4)  (i32.const 0)  (i32.const 0)  (i32.const 0) (f32.const 2.1)))  ;; r4 = FBM3(r0 * 2.1)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 3)  (i32.const 5)  (i32.const 0)  (i32.const 4)  (i32.const 0) (f32.const 0.85))) ;; r5 = domain_warp = r0 + 0.85*r4
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 10) (i32.const 6)  (i32.const 5)  (i32.const 0)  (i32.const 0) (f32.const 6.8)))  ;; r6 = SIN_WAVE(r5, 6.8)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 9)  (i32.const 7)  (i32.const 6)  (i32.const 4)  (i32.const 0) (f32.const 0.0)))  ;; r7 = SMOOTHSTEP(r6, c4)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 11) (i32.const 8)  (i32.const 7)  (i32.const 8)  (i32.const 0) (f32.const 0.0)))  ;; r8 = COLOR_RAMP(r7, c8..c10)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 1)  (i32.const 9)  (i32.const 11) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r9 = polished marble
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 1)  (i32.const 10) (i32.const 12) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r10 = rough vein
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 6)  (i32.const 11) (i32.const 9)  (i32.const 10) (i32.const 7) (f32.const 0.0)))  ;; r11 = MIX_REG(r9, r10, r7)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 12) (i32.const 12) (i32.const 5)  (i32.const 1)  (i32.const 0) (f32.const 1.4)))  ;; r12 = BUMP_NORMAL(r5, r1, 1.4)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 13) (i32.const 13) (i32.const 12) (i32.const 8)  (i32.const 11)(f32.const 0.60))) ;; r13 = clearcoat FRESNEL
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 14) (i32.const 14) (i32.const 12) (i32.const 8)  (i32.const 11)(f32.const 0.0)))  ;; r14 = PBR_SHADE
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 3)  (i32.const 15) (i32.const 14) (i32.const 13) (i32.const 0) (f32.const 0.45))) ;; r15 = r14 + 0.45*r13
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 15) (i32.const 16) (i32.const 15) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r16 = TONEMAP
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 0)  (i32.const 16) (i32.const 0)  (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; HALT(r16)

    ;; ---- SSA Program 2 at 0x1800: Brushed Anisotropic Titanium & Carbon ----
    (local.set $pc (i32.const 0x1800))
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 1)  (i32.const 4)  (i32.const 16) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r4 = aniso scale (1.5, 12, 1.5)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 4)  (i32.const 5)  (i32.const 0)  (i32.const 4)  (i32.const 0) (f32.const 0.0)))  ;; r5 = r0 * aniso_scale
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 7)  (i32.const 6)  (i32.const 5)  (i32.const 0)  (i32.const 0) (f32.const 2.8)))  ;; r6 = NOISE3D(r5 * 2.8)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 10) (i32.const 7)  (i32.const 0)  (i32.const 0)  (i32.const 0) (f32.const 14.0))) ;; r7 = SIN_WAVE(r0, 14.0)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 5)  (i32.const 8)  (i32.const 6)  (i32.const 7)  (i32.const 0) (f32.const 0.36))) ;; r8 = MIX(r6, r7, 0.36)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 9)  (i32.const 9)  (i32.const 8)  (i32.const 5)  (i32.const 0) (f32.const 0.0)))  ;; r9 = SMOOTHSTEP(r8, c5)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 11) (i32.const 10) (i32.const 9)  (i32.const 13) (i32.const 0) (f32.const 0.0)))  ;; r10 = COLOR_RAMP(r9, c13..c15)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 1)  (i32.const 11) (i32.const 18) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r11 = carbon params
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 1)  (i32.const 12) (i32.const 17) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r12 = titanium params
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 6)  (i32.const 13) (i32.const 11) (i32.const 12) (i32.const 9) (f32.const 0.0)))  ;; r13 = MIX_REG(r11, r12, r9)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 12) (i32.const 14) (i32.const 5)  (i32.const 1)  (i32.const 0) (f32.const 1.9)))  ;; r14 = BUMP_NORMAL(r5, r1, 1.9)
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 13) (i32.const 15) (i32.const 14) (i32.const 10) (i32.const 13)(f32.const 0.50))) ;; r15 = FRESNEL
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 14) (i32.const 16) (i32.const 14) (i32.const 10) (i32.const 13)(f32.const 0.0)))  ;; r16 = PBR_SHADE
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 3)  (i32.const 17) (i32.const 16) (i32.const 15) (i32.const 0) (f32.const 0.30))) ;; r17 = r16 + 0.30*r15
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 15) (i32.const 18) (i32.const 17) (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; r18 = TONEMAP
    (local.set $pc (call $emit_ins (local.get $pc) (i32.const 0)  (i32.const 18) (i32.const 0)  (i32.const 0)  (i32.const 0) (f32.const 0.0)))  ;; HALT(r18)
  )

  ;; ==========================================================================
  ;; Benchmark Entrypoint: Shade 3 Material Spheres (64x64 each) & FNV-1a Hash
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $mat i32) (local $y i32) (local $x i32)
    (local $prog_pc i32)
    (local $u f32) (local $v f32)
    (local $sx f32) (local $sy f32) (local $sz f32) (local $r2 f32)
    (local $vx f32) (local $vy f32) (local $vz f32)
    (local $cr f32) (local $cg f32) (local $cb f32)
    (local $qr i64) (local $qg i64) (local $qb i64)
    (local $hash i64)

    (call $compile_shader_graphs)

    (local.set $hash (i64.const -3750763034362895579)) ;; FNV-1a 64-bit offset basis
    (local.set $mat (i32.const 0))

    (loop $mat_loop
      (local.set $prog_pc (i32.add (i32.const 0x1000) (i32.shl (local.get $mat) (i32.const 10))))
      (local.set $y (i32.const 0))
      (loop $y_loop
        (local.set $v (f32.sub (f32.const 1.0) (f32.mul (f32.add (f32.convert_i32_u (local.get $y)) (f32.const 0.5)) (f32.const 0.03125))))
        (local.set $x (i32.const 0))
        (loop $x_loop
          (local.set $u (f32.sub (f32.mul (f32.add (f32.convert_i32_u (local.get $x)) (f32.const 0.5)) (f32.const 0.03125)) (f32.const 1.0)))

          ;; Map (u, v) in [-1, 1]^2 onto front hemisphere or backdrop plane
          (local.set $r2 (f32.add (f32.mul (local.get $u) (local.get $u)) (f32.mul (local.get $v) (local.get $v))))
          (@metadata.code.branch_hint "\01")
          (if (f32.lt (local.get $r2) (f32.const 0.96))
            (then
              (local.set $sx (local.get $u))
              (local.set $sy (local.get $v))
              (local.set $sz (f32.sqrt (f32.sub (f32.const 1.0) (local.get $r2)))))
            (else
              (local.set $sx (f32.mul (local.get $u) (f32.const 1.15)))
              (local.set $sy (f32.mul (local.get $v) (f32.const 1.15)))
              (local.set $sz (f32.const 0.25))))

          ;; r0 = world pos (offset slightly per material), r1 = unit normal
          (call $store_vec3 (i32.const 0x0400)
            (f32.add (local.get $sx) (f32.mul (f32.convert_i32_u (local.get $mat)) (f32.const 0.37)))
            (local.get $sy)
            (local.get $sz))
          (call $vec3_norm (local.get $sx) (local.get $sy) (local.get $sz))
          (local.set $vz) (local.set $vy) (local.set $vx)
          (call $store_vec3 (i32.const 0x0410) (local.get $vx) (local.get $vy) (local.get $vz))

          ;; r2 = view direction toward camera at (0, 0.2, 2.6)
          (call $vec3_norm
            (f32.neg (local.get $sx))
            (f32.sub (f32.const 0.2) (local.get $sy))
            (f32.sub (f32.const 2.6) (local.get $sz)))
          (local.set $vz) (local.set $vy) (local.set $vx)
          (call $store_vec3 (i32.const 0x0420) (local.get $vx) (local.get $vy) (local.get $vz))

          ;; Execute compiled SSA shader graph via typed ref + tail-call VM!
          (call $exec_graph (local.get $prog_pc) (i32.const 0x0400))
          (local.set $cb) (local.set $cg) (local.set $cr)

          ;; Quantize RGB to [0, 255] and mix into 64-bit FNV-1a checksum
          (local.set $qr (i64.extend_i32_u (i32.trunc_f32_u (f32.mul (call $clamp01 (local.get $cr)) (f32.const 255.0)))))
          (local.set $qg (i64.extend_i32_u (i32.trunc_f32_u (f32.mul (call $clamp01 (local.get $cg)) (f32.const 255.0)))))
          (local.set $qb (i64.extend_i32_u (i32.trunc_f32_u (f32.mul (call $clamp01 (local.get $cb)) (f32.const 255.0)))))

          (local.set $hash
            (i64.mul
              (i64.xor (local.get $hash) (i64.or (local.get $qr) (i64.or (i64.shl (local.get $qg) (i64.const 8)) (i64.shl (local.get $qb) (i64.const 16)))))
              (i64.const 1099511628211)))

          (local.set $x (i32.add (local.get $x) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $x_loop (i32.lt_u (local.get $x) (i32.const 64)))
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $y_loop (i32.lt_u (local.get $y) (i32.const 64)))
      )
      (local.set $mat (i32.add (local.get $mat) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $mat_loop (i32.lt_u (local.get $mat) (i32.const 3)))
    )

    (local.get $hash)
  )
)
