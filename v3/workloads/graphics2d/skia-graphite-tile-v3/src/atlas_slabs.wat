(module
  ;; ==========================================================================
  ;; Wasm 3.0 multi-memory atlas & deferred tile framebuffer slabs
  ;;
  ;;   Memory 0 ($m0)         : imported C++ linear memory (scene, bins, scratch)
  ;;   Memory 1 ($atlas_mask) : 1024x1024 R8 path coverage mask atlas (1 MiB)
  ;;   Memory 2 ($atlas_sdf)  : 512x512 Q8.8 SDF stroke atlas (512 KiB)
  ;;                            + 256x256 RGBA8 deferred tile framebuffer (256 KiB @ 0x80000)
  ;; ==========================================================================

  (import "main" "memory" (memory $m0 1))
  (memory $atlas_mask 16)
  (memory $atlas_sdf 16)

  (global $mask_uploads (mut i32) (i32.const 0))
  (global $mask_fetches (mut i32) (i32.const 0))
  (global $sdf_uploads (mut i32) (i32.const 0))
  (global $sdf_fetches (mut i32) (i32.const 0))
  (global $tile_commits (mut i32) (i32.const 0))

  ;; Reset both dedicated multi-memory slabs for pure idempotent execution
  (func (export "slab_reset")
    (global.set $mask_uploads (i32.const 0))
    (global.set $mask_fetches (i32.const 0))
    (global.set $sdf_uploads (i32.const 0))
    (global.set $sdf_fetches (i32.const 0))
    (global.set $tile_commits (i32.const 0))
    (memory.fill $atlas_mask (i32.const 0) (i32.const 0) (i32.const 1048576))
    (memory.fill $atlas_sdf (i32.const 0) (i32.const 0) (i32.const 786432))
  )

  ;; Upload a scanline of R8 coverage mask from C++ memory ($m0) -> $atlas_mask (1024 stride)
  (func (export "mask_atlas_upload_row")
    (param $ax i32) (param $ay i32) (param $src_m0 i32) (param $w i32)
    (local $dst i32)
    (local.set $dst (i32.add (i32.shl (local.get $ay) (i32.const 10)) (local.get $ax)))
    (memory.copy $atlas_mask $m0 (local.get $dst) (local.get $src_m0) (local.get $w))
    (global.set $mask_uploads (i32.add (global.get $mask_uploads) (i32.const 1)))
  )

  ;; Fetch a cached R8 coverage mask scanline from $atlas_mask -> C++ tile scratch ($m0)
  (func (export "mask_atlas_fetch_row")
    (param $ax i32) (param $ay i32) (param $dst_m0 i32) (param $w i32)
    (local $src i32)
    (local.set $src (i32.add (i32.shl (local.get $ay) (i32.const 10)) (local.get $ax)))
    (memory.copy $m0 $atlas_mask (local.get $dst_m0) (local.get $src) (local.get $w))
    (global.set $mask_fetches (i32.add (global.get $mask_fetches) (i32.const 1)))
  )

  ;; Upload a scanline of Q8.8 i16 SDF values from $m0 -> $atlas_sdf (512 i16 = 1024 B stride)
  (func (export "sdf_atlas_upload_row")
    (param $ax i32) (param $ay i32) (param $src_m0 i32) (param $w_px i32)
    (local $dst i32)
    (local.set $dst (i32.add (i32.shl (local.get $ay) (i32.const 10)) (i32.shl (local.get $ax) (i32.const 1))))
    (memory.copy $atlas_sdf $m0 (local.get $dst) (local.get $src_m0) (i32.shl (local.get $w_px) (i32.const 1)))
    (global.set $sdf_uploads (i32.add (global.get $sdf_uploads) (i32.const 1)))
  )

  ;; Fetch a cached Q8.8 i16 SDF scanline from $atlas_sdf -> $m0
  (func (export "sdf_atlas_fetch_row")
    (param $ax i32) (param $ay i32) (param $dst_m0 i32) (param $w_px i32)
    (local $src i32)
    (local.set $src (i32.add (i32.shl (local.get $ay) (i32.const 10)) (i32.shl (local.get $ax) (i32.const 1))))
    (memory.copy $m0 $atlas_sdf (local.get $dst_m0) (local.get $src) (i32.shl (local.get $w_px) (i32.const 1)))
    (global.set $sdf_fetches (i32.add (global.get $sdf_fetches) (i32.const 1)))
  )

  ;; Commit a completed tile_w x tile_h RGBA8 tile from $m0 -> $atlas_sdf framebuffer (@ 0x80000, stride 256*4 = 1024 B)
  (func (export "fb_commit_tile")
    (param $tx i32) (param $ty i32) (param $src_m0 i32) (param $tw i32) (param $th i32)
    (local $row i32)
    (local $row_bytes i32)
    (local $dst i32)
    (local $src i32)
    (local.set $row_bytes (i32.shl (local.get $tw) (i32.const 2)))
    (local.set $row (i32.const 0))
    (local.set $src (local.get $src_m0))
    (local.set $dst
      (i32.add (i32.const 524288)
        (i32.add (i32.shl (local.get $ty) (i32.const 10)) (i32.shl (local.get $tx) (i32.const 2)))))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $row) (local.get $th)))
        (memory.copy $atlas_sdf $m0 (local.get $dst) (local.get $src) (local.get $row_bytes))
        (local.set $dst (i32.add (local.get $dst) (i32.const 1024)))
        (local.set $src (i32.add (local.get $src) (local.get $row_bytes)))
        (local.set $row (i32.add (local.get $row) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $tile_commits (i32.add (global.get $tile_commits) (i32.const 1)))
  )

  ;; Read back a full 256-pixel RGBA8 framebuffer row from $atlas_sdf (@ 0x80000) -> $m0
  (func (export "fb_read_row")
    (param $y i32) (param $dst_m0 i32)
    (local $src i32)
    (local.set $src (i32.add (i32.const 524288) (i32.shl (local.get $y) (i32.const 10))))
    (memory.copy $m0 $atlas_sdf (local.get $dst_m0) (local.get $src) (i32.const 1024))
  )

  ;; Direct multi-memory FNV-1a digest over both non-exported slabs + transfer counters
  (func (export "slabs_digest") (result i64)
    (local $h i64)
    (local $off i32)
    (local.set $h (i64.const 0xcbf29ce484222325))

    ;; Strided sample across $atlas_mask (Memory 1)
    (local.set $off (i32.const 0))
    (block $d1
      (loop $l1
        (br_if $d1 (i32.ge_u (local.get $off) (i32.const 1048576)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $atlas_mask (local.get $off))) (i64.const 0x100000001b3)))
        (local.set $off (i32.add (local.get $off) (i32.const 64)))
        (br $l1)
      )
    )

    ;; Full hash of SDF atlas & 256x256 RGBA8 framebuffer slab in $atlas_sdf (Memory 2)
    (local.set $off (i32.const 0))
    (block $d2
      (loop $l2
        (br_if $d2 (i32.ge_u (local.get $off) (i32.const 524288)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $atlas_sdf (local.get $off))) (i64.const 0x100000001b3)))
        (local.set $off (i32.add (local.get $off) (i32.const 64)))
        (br $l2)
      )
    )

    ;; Every 8 bytes of the 256x256 RGBA8 framebuffer (0x80000..0xC0000)
    (local.set $off (i32.const 524288))
    (block $d3
      (loop $l3
        (br_if $d3 (i32.ge_u (local.get $off) (i32.const 786432)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $atlas_sdf (local.get $off))) (i64.const 0x100000001b3)))
        (local.set $off (i32.add (local.get $off) (i32.const 8)))
        (br $l3)
      )
    )

    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $mask_uploads))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $mask_fetches))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $sdf_uploads))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $sdf_fetches))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $tile_commits))) (i64.const 0x100000001b3)))
    (local.get $h)
  )
)
