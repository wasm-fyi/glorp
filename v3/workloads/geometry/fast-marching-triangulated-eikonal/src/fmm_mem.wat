(module
  (import "env" "memory" (memory $mem0 1))

  ;; Secondary linear memory (16 pages = 1 MiB) storing geodesic wavefront distance
  ;; snapshots and per-vertex multi-source Voronoi labels for relaxed-SIMD metrics.
  ;; Layout in $fmm_mem:
  ;;   [0x00000 .. 0x10000): float32 dist[16384]
  ;;   [0x10000 .. 0x20000): float32 prev_dist[16384]
  ;;   [0x20000 .. 0x30000): int32   source_id[16384]
  (memory $fmm_mem 16)

  (global $DIST_BASE i32 (i32.const 0x00000))
  (global $PREV_BASE i32 (i32.const 0x10000))
  (global $SRC_BASE  i32 (i32.const 0x20000))

  (func (export "fmm_mem_reset")
    (memory.fill $fmm_mem (i32.const 0) (i32.const 0) (i32.const 0x30000))
  )

  (func (export "fmm_mem_store_vertex") (param $vid i32) (param $dist f32) (param $prev f32) (param $src i32)
    (local $off i32)
    (local.set $off (i32.shl (local.get $vid) (i32.const 2)))
    (f32.store $fmm_mem (i32.add (global.get $DIST_BASE) (local.get $off)) (local.get $dist))
    (f32.store $fmm_mem (i32.add (global.get $PREV_BASE) (local.get $off)) (local.get $prev))
    (i32.store $fmm_mem (i32.add (global.get $SRC_BASE)  (local.get $off)) (local.get $src))
  )

  ;; Compute sum(dist^2) and sum((dist - prev)^2) across 4-vertex lanes in $fmm_mem
  ;; using relaxed-SIMD FMA and store 2 float32 results into $mem0 at out_ptr.
  (func (export "fmm_mem_wavefront_metrics") (param $n_verts i32) (param $out_ptr i32)
    (local $i i32)
    (local $off i32)
    (local $d v128)
    (local $p v128)
    (local $diff v128)
    (local $acc_e v128)
    (local $acc_d v128)

    (local.set $acc_e (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $acc_d (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $i (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.gt_u (i32.add (local.get $i) (i32.const 4)) (local.get $n_verts)))
        (local.set $off (i32.shl (local.get $i) (i32.const 2)))
        (local.set $d (v128.load $fmm_mem (i32.add (global.get $DIST_BASE) (local.get $off))))
        (local.set $p (v128.load $fmm_mem (i32.add (global.get $PREV_BASE) (local.get $off))))
        (local.set $diff (f32x4.sub (local.get $d) (local.get $p)))
        (local.set $acc_e (f32x4.relaxed_madd (local.get $d) (local.get $d) (local.get $acc_e)))
        (local.set $acc_d (f32x4.relaxed_madd (local.get $diff) (local.get $diff) (local.get $acc_d)))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $lp)
      )
    )

    (f32.store $mem0 (local.get $out_ptr)
      (f32.add
        (f32.add (f32x4.extract_lane 0 (local.get $acc_e)) (f32x4.extract_lane 1 (local.get $acc_e)))
        (f32.add (f32x4.extract_lane 2 (local.get $acc_e)) (f32x4.extract_lane 3 (local.get $acc_e)))))
    (f32.store $mem0 (i32.add (local.get $out_ptr) (i32.const 4))
      (f32.add
        (f32.add (f32x4.extract_lane 0 (local.get $acc_d)) (f32x4.extract_lane 1 (local.get $acc_d)))
        (f32.add (f32x4.extract_lane 2 (local.get $acc_d)) (f32x4.extract_lane 3 (local.get $acc_d)))))
  )
)
