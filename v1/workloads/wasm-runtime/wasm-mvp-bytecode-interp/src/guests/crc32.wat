(module
  (memory (export "mem") 1 4)
  (global $table_ready (mut i32) (i32.const 0))

  ;; Standard IEEE 802.3 CRC32 test vectors embedded via active Data segments
  (data (i32.const 0x2000) "123456789")
  (data (i32.const 0x2010) "The quick brown fox jumps over the lazy dog")
  (data (i32.const 0x2040) "WebAssembly 1.0 MVP Self-Hosted Interpreter Checksum Vector!")

  ;; Start function: build the 256-entry IEEE 802.3 CRC32 lookup table at 0x0000..0x03FF
  (func $init_crc_table
    (local $i i32)
    (local $j i32)
    (local $c i32)
    (local.set $i (i32.const 0))
    (block $outer_done
      (loop $outer
        (br_if $outer_done (i32.ge_u (local.get $i) (i32.const 256)))
        (local.set $c (local.get $i))
        (local.set $j (i32.const 0))
        (block $inner_done
          (loop $inner
            (br_if $inner_done (i32.ge_u (local.get $j) (i32.const 8)))
            (if (i32.and (local.get $c) (i32.const 1))
              (then
                (local.set $c (i32.xor (i32.shr_u (local.get $c) (i32.const 1)) (i32.const 0xEDB88320)))
              )
              (else
                (local.set $c (i32.shr_u (local.get $c) (i32.const 1)))
              )
            )
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $inner)
          )
        )
        (i32.store (i32.shl (local.get $i) (i32.const 2)) (local.get $c))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $outer)
      )
    )
    (global.set $table_ready (i32.const 1))
  )

  (start $init_crc_table)

  ;; Table-driven IEEE 802.3 CRC32 over mem[ptr .. ptr+len)
  (func $crc32 (export "crc32") (param $ptr i32) (param $len i32) (result i32)
    (local $crc i32)
    (local $i i32)
    (local $b i32)
    (local $idx i32)
    (local.set $crc (i32.const -1))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $b (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
        (local.set $idx (i32.and (i32.xor (local.get $crc) (local.get $b)) (i32.const 255)))
        (local.set $crc
          (i32.xor
            (i32.shr_u (local.get $crc) (i32.const 8))
            (i32.load (i32.shl (local.get $idx) (i32.const 2)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.xor (local.get $crc) (i32.const -1))
  )

  ;; Adler-32 checksum over mem[ptr .. ptr+len)
  (func $adler32 (export "adler32") (param $ptr i32) (param $len i32) (result i32)
    (local $s1 i32)
    (local $s2 i32)
    (local $i i32)
    (local.set $s1 (i32.const 1))
    (local.set $s2 (i32.const 0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $s1
          (i32.rem_u
            (i32.add (local.get $s1) (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
            (i32.const 65521)
          )
        )
        (local.set $s2 (i32.rem_u (i32.add (local.get $s2) (local.get $s1)) (i32.const 65521)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.or (i32.shl (local.get $s2) (i32.const 16)) (local.get $s1))
  )

  ;; Verify the 3 embedded active-data test vectors + start-function flag
  (func (export "check_vectors") (result i64)
    (local $c1 i32)
    (local $c2 i32)
    (local $c3 i32)
    (local $a3 i32)
    (local.set $c1 (call $crc32 (i32.const 0x2000) (i32.const 9)))
    (local.set $c2 (call $crc32 (i32.const 0x2010) (i32.const 43)))
    (local.set $c3 (call $crc32 (i32.const 0x2040) (i32.const 60)))
    (local.set $a3 (call $adler32 (i32.const 0x2040) (i32.const 60)))
    ;; Pack (c1 ^ c2) in upper 32 bits, (c3 ^ a3 ^ table_ready) in lower 32 bits
    (i64.or
      (i64.shl (i64.extend_i32_u (i32.xor (local.get $c1) (local.get $c2))) (i64.const 32))
      (i64.extend_i32_u (i32.xor (i32.xor (local.get $c3) (local.get $a3)) (global.get $table_ready)))
    )
  )

  ;; Grow guest memory to >= 2 pages, fill a buffer at 0x10000 using a br_table 4-way mixer,
  ;; and compute combined (CRC32 << 32) | Adler32
  (func (export "grow_fill_and_hash") (param $seed i32) (param $len i32) (result i64)
    (local $pages i32)
    (local $old_pages i32)
    (local $i i32)
    (local $x i32)
    (local $mode i32)
    (local $byte_val i32)
    (local $crc i32)
    (local $adl i32)

    (local.set $pages (memory.size))
    (if (i32.lt_u (local.get $pages) (i32.const 2))
      (then
        (local.set $old_pages (memory.grow (i32.const 1)))
        (if (i32.eq (local.get $old_pages) (i32.const -1))
          (then (return (i64.const 0)))
        )
      )
    )

    (local.set $x (local.get $seed))
    (local.set $i (i32.const 0))
    (block $fill_done
      (loop $fill
        (br_if $fill_done (i32.ge_u (local.get $i) (local.get $len)))
        ;; xorshift32
        (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
        (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
        (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
        (local.set $mode (i32.and (local.get $i) (i32.const 3)))

        (block $out
          (block $m3
            (block $m2
              (block $m1
                (block $m0
                  (br_table $m0 $m1 $m2 $m3 $m0 (local.get $mode))
                )
                (local.set $byte_val (i32.and (local.get $x) (i32.const 255)))
                (br $out)
              )
              (local.set $byte_val (i32.and (i32.rotl (local.get $x) (i32.const 7)) (i32.const 255)))
              (br $out)
            )
            (local.set $byte_val (i32.and (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 16))) (i32.const 255)))
            (br $out)
          )
          (local.set $byte_val (i32.and (i32.add (i32.rotr (local.get $x) (i32.const 11)) (local.get $i)) (i32.const 255)))
        )

        (i32.store8 (i32.add (i32.const 0x10000) (local.get $i)) (local.get $byte_val))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $fill)
      )
    )

    (local.set $crc (call $crc32 (i32.const 0x10000) (local.get $len)))
    (local.set $adl (call $adler32 (i32.const 0x10000) (local.get $len)))
    (i64.or
      (i64.shl (i64.extend_i32_u (local.get $crc)) (i64.const 32))
      (i64.extend_i32_u (local.get $adl))
    )
  )
)
