(module
  (import "main" "memory" (memory $mem0 1))
  ;; Wasm 3.0 Memory64 segment for .shp/.shx binary images
  (memory $shp64 i64 4)

  ;; Wasm 3.0 Exception Tags for Shapefile structural & index errors
  (tag $exn_bad_filecode (param i32))
  (tag $exn_shx_mismatch (param i32 i32))
  (tag $exn_bbox_violation (param i32))

  (func (export "shp64_reset")
    (memory.fill $shp64 (i64.const 0) (i32.const 0) (i64.const 262144))
  )

  (func (export "shp64_upload") (param $src32 i32) (param $len i32) (param $dst64 i64)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store8 $shp64
          (i64.add (local.get $dst64) (i64.extend_i32_u (local.get $i)))
          (i32.load8_u $mem0 (i32.add (local.get $src32) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func (export "shp64_clone") (param $dst64 i64) (param $src64 i64) (param $len i32)
    (memory.copy $shp64 $shp64
      (local.get $dst64)
      (local.get $src64)
      (i64.extend_i32_u (local.get $len)))
  )

  (func $read_be32_64 (param $addr i64) (result i32)
    (i32.or
      (i32.or
        (i32.shl (i32.load8_u $shp64 (local.get $addr)) (i32.const 24))
        (i32.shl (i32.load8_u $shp64 (i64.add (local.get $addr) (i64.const 1))) (i32.const 16)))
      (i32.or
        (i32.shl (i32.load8_u $shp64 (i64.add (local.get $addr) (i64.const 2))) (i32.const 8))
        (i32.load8_u $shp64 (i64.add (local.get $addr) (i64.const 3)))))
  )

  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  (func $validate_inner (param $shp_off i64) (param $shp_len i32) (param $shx_off i64) (param $shx_len i32) (result i64)
    (local $code i32)
    (local $shx_code i32)
    (local $n_recs i32)
    (local $i i32)
    (local $entry_addr i64)
    (local $rec_off_bytes i64)
    (local $shx_words i32)
    (local $shp_words i32)
    (local $rec_num i32)
    (local $stype i32)
    (local $xmin f64)
    (local $ymin f64)
    (local $xmax f64)
    (local $ymax f64)
    (local $gxmin f64)
    (local $gymin f64)
    (local $gxmax f64)
    (local $gymax f64)
    (local $acc i64)

    (if (i32.or (i32.lt_u (local.get $shp_len) (i32.const 100)) (i32.lt_u (local.get $shx_len) (i32.const 100)))
      (then (throw $exn_shx_mismatch (local.get $shp_len) (local.get $shx_len))))

    (local.set $code (call $read_be32_64 (local.get $shp_off)))
    (local.set $shx_code (call $read_be32_64 (local.get $shx_off)))
    (if (i32.ne (local.get $code) (i32.const 9994))
      (then (throw $exn_bad_filecode (local.get $code))))
    (if (i32.ne (local.get $shx_code) (i32.const 9994))
      (then (throw $exn_bad_filecode (local.get $shx_code))))

    ;; Global bounding box from .shp header (bytes 36..68, little-endian f64)
    (local.set $gxmin (f64.load $shp64 (i64.add (local.get $shp_off) (i64.const 36))))
    (local.set $gymin (f64.load $shp64 (i64.add (local.get $shp_off) (i64.const 44))))
    (local.set $gxmax (f64.load $shp64 (i64.add (local.get $shp_off) (i64.const 52))))
    (local.set $gymax (f64.load $shp64 (i64.add (local.get $shp_off) (i64.const 60))))

    (local.set $n_recs (i32.div_u (i32.sub (local.get $shx_len) (i32.const 100)) (i32.const 8)))
    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n_recs)))
        (local.set $entry_addr
          (i64.add (local.get $shx_off) (i64.add (i64.const 100) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 8)))))
        (local.set $rec_off_bytes
          (i64.mul (i64.extend_i32_u (call $read_be32_64 (local.get $entry_addr))) (i64.const 2)))
        (local.set $shx_words (call $read_be32_64 (i64.add (local.get $entry_addr) (i64.const 4))))

        (if (i64.gt_u (i64.add (local.get $rec_off_bytes) (i64.const 8)) (i64.extend_i32_u (local.get $shp_len)))
          (then (throw $exn_shx_mismatch (local.get $i) (i32.wrap_i64 (local.get $rec_off_bytes)))))

        (local.set $rec_num (call $read_be32_64 (i64.add (local.get $shp_off) (local.get $rec_off_bytes))))
        (local.set $shp_words (call $read_be32_64 (i64.add (local.get $shp_off) (i64.add (local.get $rec_off_bytes) (i64.const 4)))))

        (if (i32.ne (local.get $rec_num) (i32.add (local.get $i) (i32.const 1)))
          (then (throw $exn_shx_mismatch (local.get $rec_num) (i32.add (local.get $i) (i32.const 1)))))
        (if (i32.ne (local.get $shp_words) (local.get $shx_words))
          (then (throw $exn_shx_mismatch (local.get $shp_words) (local.get $shx_words))))

        (local.set $stype (i32.load $shp64 (i64.add (local.get $shp_off) (i64.add (local.get $rec_off_bytes) (i64.const 8)))))
        (if (i32.eq (local.get $stype) (i32.const 5))
          (then
            (local.set $xmin (f64.load $shp64 (i64.add (local.get $shp_off) (i64.add (local.get $rec_off_bytes) (i64.const 12)))))
            (local.set $ymin (f64.load $shp64 (i64.add (local.get $shp_off) (i64.add (local.get $rec_off_bytes) (i64.const 20)))))
            (local.set $xmax (f64.load $shp64 (i64.add (local.get $shp_off) (i64.add (local.get $rec_off_bytes) (i64.const 28)))))
            (local.set $ymax (f64.load $shp64 (i64.add (local.get $shp_off) (i64.add (local.get $rec_off_bytes) (i64.const 36)))))
            (if (i32.or (f64.gt (local.get $xmin) (local.get $xmax)) (f64.gt (local.get $ymin) (local.get $ymax)))
              (then (throw $exn_bbox_violation (local.get $rec_num))))
            (if (i32.or
                  (i32.or (f64.lt (local.get $xmin) (local.get $gxmin)) (f64.gt (local.get $xmax) (local.get $gxmax)))
                  (i32.or (f64.lt (local.get $ymin) (local.get $gymin)) (f64.gt (local.get $ymax) (local.get $gymax))))
              (then (throw $exn_bbox_violation (local.get $rec_num))))
            (local.set $acc (call $mix64 (local.get $acc) (i64.reinterpret_f64 (local.get $xmin))))
            (local.set $acc (call $mix64 (local.get $acc) (i64.reinterpret_f64 (local.get $ymax))))
          )
        )
        (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $shp_words))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i64.and (local.get $acc) (i64.const 0x00ffffffffffffff))
  )

  ;; Validates .shp + .shx inside memory64, catching Wasm 3.0 exceptions into status tag
  (func (export "shp64_validate_pair") (param $shp_off i64) (param $shp_len i32) (param $shx_off i64) (param $shx_len i32) (result i64)
    (local $v0 i32)
    (local $v1 i32)
    (block $on_filecode (result i32)
      (block $on_shx (result i32 i32)
        (block $on_bbox (result i32)
          (try_table
            (catch $exn_bad_filecode $on_filecode)
            (catch $exn_shx_mismatch $on_shx)
            (catch $exn_bbox_violation $on_bbox)
            (return (call $validate_inner (local.get $shp_off) (local.get $shp_len) (local.get $shx_off) (local.get $shx_len)))
          )
          (return (i64.const 0))
        )
        (local.set $v0)
        (return (i64.or (i64.const 0x0300000000000000) (i64.extend_i32_u (local.get $v0))))
      )
      (local.set $v1)
      (local.set $v0)
      (return (i64.or (i64.const 0x0200000000000000) (i64.xor (i64.extend_i32_u (local.get $v0)) (i64.shl (i64.extend_i32_u (local.get $v1)) (i64.const 16)))))
    )
    (local.set $v0)
    (i64.or (i64.const 0x0100000000000000) (i64.extend_i32_u (local.get $v0)))
  )
)
