(module
  ;; ==========================================================================
  ;; Wasm 3.0 Typed Exception Tags (zero branch-error return boilerplate!)
  ;; ==========================================================================
  (tag $err_bad_btype (param i32))        ;; reserved BTYPE=3
  (tag $err_stored_len (param i32 i32))   ;; stored LEN != ~NLEN
  (tag $err_bad_symbol (param i32))       ;; invalid lit/len (286..287), dist (30..31), or code
  (tag $err_bad_distance (param i32 i32)) ;; lookback distance > out_pos
  (tag $err_truncated (param i32))        ;; unexpected EOF in bitstream
  (tag $err_huffman_tree (param i32))     ;; oversubscribed or empty Huffman tree

  ;; Linear memory: 2 pages (128 KiB)
  (memory 2)

  ;; ==========================================================================
  ;; Embedded RFC 1951 DEFLATE Streams (4 valid + 6 corrupt)
  ;; ==========================================================================
  ;; Stream 0 (offset 0, len 58): valid stored block (raw=53, fnv32=862537680)
  (data (i32.const 0)
    "\01\35\00\ca\ff\52\46\43\31\39\35\31\20\73\74\6f\72\65\64\20\62\6c\6f\63\6b\20\70\61\79\6c\6f\61\64\3a\20\68\65\6c\6c\6f\20\77\61\73\6d\33\20\65\78\63\65\70\74\69\6f\6e\73\21"
  )
  ;; Stream 1 (offset 64, len 58): valid fixed Huffman (raw=340, fnv32=742172897)
  (data (i32.const 64)
    "\73\74\04\02\27\10\70\1c\94\ac\90\8c\54\85\c2\d2\cc\e4\6c\85\a4\a2\fc\f2\3c\85\b4\fc\0a\85\ac\d2\dc\82\62\85\fc\b2\d4\22\85\12\a0\74\4e\62\55\a5\42\4a\7e\ba\9e\c2\20\51\0c\00"
  )
  ;; Stream 2 (offset 128, len 208): valid dynamic Huffman (raw=1506, fnv32=518603571)
  (data (i32.const 128)
    "\ed\8f\c1\4a\03\31\10\86\5f\e5\f7\66\c1\2e\16\91\e2\b1\68\8b\87\9e\44\28\78\59\26\c9\c4\0c\66\27\4b\92\b2\ed\db\9b\55\9f\42\f6\34\87\7f\e6\9f\ef\3b\b1\d9\95\c2\83\89\57\3c\74\f7\10\ad\39\b9\b3\e5\02\be\58\1e\ab\24\45\20\75\51\f4\13\b7\35\5f\fb\4a\26\f2\1d\6a\c8\69\fa\1b\7d\66\bf\42\db\82\c9\a4\36\20\b4\9e\9f\83\81\2b\39\aa\d4\d9\e4\b8\fb\4d\fb\39\5d\c1\a7\0c\4f\a5\ae\47\aa\01\8e\6d\1a\c6\cc\a5\b4\8f\37\78\3b\3c\63\f3\f4\b8\c1\cb\fe\70\dc\bd\ef\d1\52\23\da\b0\8e\1f\db\2d\4a\14\37\f7\4f\a2\2e\4d\30\64\bf\d6\8d\81\33\eb\8c\3e\49\6b\b4\a4\49\c5\52\c4\eb\d9\fb\81\14\ad\de\cb\05\33\4a\e9\70\5a\d4\17\f5\45\7d\51\ff\df\ea\df"
  )
  ;; Stream 3 (offset 352, len 54): valid multi-block Fixed+Stored+Fixed (raw=180, fnv32=1945113022)
  (data (i32.const 352)
    "\f2\48\4d\4c\49\2d\d2\75\ca\c9\4f\ce\d6\35\30\b0\f2\20\c0\07\00\00\00\ff\ff\f3\cd\4c\49\c9\49\d5\75\cb\ac\48\4d\d1\35\30\d4\2d\4a\2d\48\4d\2c\c1\4a\29\d2\4a\2d\00"
  )
  ;; Corrupt streams (offsets 416..496)
  ;; Stream 4 (offset 416, len 2): BTYPE=3 -> $err_bad_btype
  (data (i32.const 416) "\07\00")
  ;; Stream 5 (offset 432, len 10): stored LEN != ~NLEN -> $err_stored_len
  (data (i32.const 432) "\01\05\00\00\00\41\42\43\44\45")
  ;; Stream 6 (offset 448, len 6): truncated before EOB -> $err_truncated
  (data (i32.const 448) "\73\74\04\02\27\10")
  ;; Stream 7 (offset 464, len 2): invalid symbol 286 -> $err_bad_symbol
  (data (i32.const 464) "\1b\03")
  ;; Stream 8 (offset 480, len 3): invalid lookback distance -> $err_bad_distance
  (data (i32.const 480) "\03\02\00")
  ;; Stream 9 (offset 496, len 4): oversubscribed dynamic Huffman -> $err_huffman_tree
  (data (i32.const 496) "\05\00\92\04")

  ;; ==========================================================================
  ;; RFC 1951 Constant Tables at 0x0400..0x04FF
  ;; ==========================================================================
  ;; Length base table (29 x u16 LE at 0x0400)
  (data (i32.const 1024)
    "\03\00\04\00\05\00\06\00\07\00\08\00\09\00\0a\00"
    "\0b\00\0d\00\0f\00\11\00\13\00\17\00\1b\00\1f\00"
    "\23\00\2b\00\33\00\3b\00\43\00\53\00\63\00\73\00"
    "\83\00\a3\00\c3\00\e3\00\02\01"
  )
  ;; Length extra bits (29 x u8 at 0x0440 = 1088)
  (data (i32.const 1088)
    "\00\00\00\00\00\00\00\00\01\01\01\01\02\02\02\02"
    "\03\03\03\03\04\04\04\04\05\05\05\05\00"
  )
  ;; Distance base table (30 x u16 LE at 0x0460 = 1120)
  (data (i32.const 1120)
    "\01\00\02\00\03\00\04\00\05\00\07\00\09\00\0d\00"
    "\11\00\19\00\21\00\31\00\41\00\61\00\81\00\c1\00"
    "\01\01\81\01\01\02\01\03\01\04\01\06\01\08\01\0c"
    "\01\10\01\18\01\20\01\30\01\40\01\60"
  )
  ;; Distance extra bits (30 x u8 at 0x04A0 = 1184)
  (data (i32.const 1184)
    "\00\00\00\00\01\01\02\02\03\03\04\04\05\05\06\06"
    "\07\07\08\08\09\09\0a\0a\0b\0b\0c\0c\0d\0d"
  )
  ;; Dynamic code-length alphabet permutation order (19 x u8 at 0x04C0 = 1216)
  (data (i32.const 1216)
    "\10\11\12\00\08\07\09\06\0a\05\0b\04\0c\03\0d\02\0e\01\0f"
  )

  ;; Memory region constants
  (global $SCRATCH_LENS i32 (i32.const 2048))  ;; 0x0800: 320 u8 code lengths
  (global $SCRATCH_OFFS i32 (i32.const 2560))  ;; 0x0A00: 16 i32 canonical offsets
  (global $TBL_LIT      i32 (i32.const 4096))  ;; 0x1000: counts[16] + symbols[288]
  (global $TBL_DIST     i32 (i32.const 8192))  ;; 0x2000: counts[16] + symbols[32]
  (global $TBL_CL       i32 (i32.const 10240)) ;; 0x2800: counts[16] + symbols[19]
  (global $OUT_BASE     i32 (i32.const 16384)) ;; 0x4000: decompressed output buffer
  (global $OUT_LIMIT    i32 (i32.const 32768)) ;; 32 KiB max output

  ;; Bitstream & output cursors (reset per inflate call)
  (global $in_pos   (mut i32) (i32.const 0))
  (global $in_end   (mut i32) (i32.const 0))
  (global $bitbuf   (mut i32) (i32.const 0))
  (global $bitcnt   (mut i32) (i32.const 0))
  (global $out_len  (mut i32) (i32.const 0))
  (global $rethrows (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Fail-Fast Bitstream Reader (throws $err_truncated on unexpected EOF)
  ;; ==========================================================================
  (func $read_bits (param $n i32) (result i32)
    (local $res i32)
    (block $done
      (loop $fill
        (@metadata.code.branch_hint "\01")
        (br_if $done (i32.ge_u (global.get $bitcnt) (local.get $n)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ge_u (global.get $in_pos) (global.get $in_end))
          (then (throw $err_truncated (global.get $in_pos)))
        )
        (global.set $bitbuf
          (i32.or
            (global.get $bitbuf)
            (i32.shl (i32.load8_u (global.get $in_pos)) (global.get $bitcnt))
          )
        )
        (global.set $in_pos (i32.add (global.get $in_pos) (i32.const 1)))
        (global.set $bitcnt (i32.add (global.get $bitcnt) (i32.const 8)))
        (br $fill)
      )
    )
    (local.set $res
      (i32.and
        (global.get $bitbuf)
        (i32.sub (i32.shl (i32.const 1) (local.get $n)) (i32.const 1))
      )
    )
    (global.set $bitbuf (i32.shr_u (global.get $bitbuf) (local.get $n)))
    (global.set $bitcnt (i32.sub (global.get $bitcnt) (local.get $n)))
    (local.get $res)
  )

  (func $read_bit (result i32)
    (local $b i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (global.get $bitcnt))
      (then
        (@metadata.code.branch_hint "\00")
        (if (i32.ge_u (global.get $in_pos) (global.get $in_end))
          (then (throw $err_truncated (global.get $in_pos)))
        )
        (global.set $bitbuf (i32.load8_u (global.get $in_pos)))
        (global.set $in_pos (i32.add (global.get $in_pos) (i32.const 1)))
        (global.set $bitcnt (i32.const 8))
      )
    )
    (local.set $b (i32.and (global.get $bitbuf) (i32.const 1)))
    (global.set $bitbuf (i32.shr_u (global.get $bitbuf) (i32.const 1)))
    (global.set $bitcnt (i32.sub (global.get $bitcnt) (i32.const 1)))
    (local.get $b)
  )

  (func $align_byte
    (global.set $bitbuf (i32.const 0))
    (global.set $bitcnt (i32.const 0))
  )

  (func $read_byte_aligned (result i32)
    (local $b i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (global.get $in_pos) (global.get $in_end))
      (then (throw $err_truncated (global.get $in_pos)))
    )
    (local.set $b (i32.load8_u (global.get $in_pos)))
    (global.set $in_pos (i32.add (global.get $in_pos) (i32.const 1)))
    (local.get $b)
  )

  ;; ==========================================================================
  ;; Canonical Huffman Table Builder (throws $err_huffman_tree on oversubscribed)
  ;;   $tbl_base: counts[0..15] (i32) at base, symbols[] (u16) at base+64
  ;;   $len_ptr:  array of $nsym u8 bit-lengths
  ;; ==========================================================================
  (func $build_huff (param $tbl_base i32) (param $len_ptr i32) (param $nsym i32)
    (local $i i32)
    (local $l i32)
    (local $left i32)
    (local $c i32)
    (local $off i32)

    ;; Zero counts[0..15]
    (memory.fill (local.get $tbl_base) (i32.const 0) (i32.const 64))

    ;; Tally code-length histogram
    (local.set $i (i32.const 0))
    (block $t_done
      (loop $t_lp
        (br_if $t_done (i32.ge_u (local.get $i) (local.get $nsym)))
        (local.set $l (i32.load8_u (i32.add (local.get $len_ptr) (local.get $i))))
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (local.get $l) (i32.const 15))
          (then (throw $err_huffman_tree (local.get $l)))
        )
        (i32.store
          (i32.add (local.get $tbl_base) (i32.shl (local.get $l) (i32.const 2)))
          (i32.add
            (i32.load (i32.add (local.get $tbl_base) (i32.shl (local.get $l) (i32.const 2))))
            (i32.const 1)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $t_lp)
      )
    )

    ;; Check Kraft inequality (left starts at 1; each length doubles left and subtracts count[l])
    (local.set $left (i32.const 1))
    (local.set $l (i32.const 1))
    (block $k_done
      (loop $k_lp
        (br_if $k_done (i32.gt_u (local.get $l) (i32.const 15)))
        (local.set $c (i32.load (i32.add (local.get $tbl_base) (i32.shl (local.get $l) (i32.const 2)))))
        (local.set $left (i32.sub (i32.shl (local.get $left) (i32.const 1)) (local.get $c)))
        (@metadata.code.branch_hint "\00")
        (if (i32.lt_s (local.get $left) (i32.const 0))
          (then (throw $err_huffman_tree (local.get $left)))
        )
        (local.set $l (i32.add (local.get $l) (i32.const 1)))
        (br $k_lp)
      )
    )

    ;; Compute starting offsets per code length in $SCRATCH_OFFS
    (i32.store (i32.add (global.get $SCRATCH_OFFS) (i32.const 4)) (i32.const 0))
    (local.set $l (i32.const 1))
    (block $o_done
      (loop $o_lp
        (br_if $o_done (i32.ge_u (local.get $l) (i32.const 15)))
        (i32.store
          (i32.add (global.get $SCRATCH_OFFS) (i32.shl (i32.add (local.get $l) (i32.const 1)) (i32.const 2)))
          (i32.add
            (i32.load (i32.add (global.get $SCRATCH_OFFS) (i32.shl (local.get $l) (i32.const 2))))
            (i32.load (i32.add (local.get $tbl_base) (i32.shl (local.get $l) (i32.const 2))))
          )
        )
        (local.set $l (i32.add (local.get $l) (i32.const 1)))
        (br $o_lp)
      )
    )

    ;; Sort symbols into canonical order
    (local.set $i (i32.const 0))
    (block $s_done
      (loop $s_lp
        (br_if $s_done (i32.ge_u (local.get $i) (local.get $nsym)))
        (local.set $l (i32.load8_u (i32.add (local.get $len_ptr) (local.get $i))))
        (if (local.get $l)
          (then
            (local.set $off
              (i32.load (i32.add (global.get $SCRATCH_OFFS) (i32.shl (local.get $l) (i32.const 2)))))
            (i32.store16
              (i32.add (i32.add (local.get $tbl_base) (i32.const 64)) (i32.shl (local.get $off) (i32.const 1)))
              (local.get $i)
            )
            (i32.store
              (i32.add (global.get $SCRATCH_OFFS) (i32.shl (local.get $l) (i32.const 2)))
              (i32.add (local.get $off) (i32.const 1))
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $s_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Canonical Huffman Symbol Decoder (throws $err_bad_symbol on invalid code)
  ;; ==========================================================================
  (func $decode_huff (param $tbl_base i32) (result i32)
    (local $code i32)
    (local $first i32)
    (local $index i32)
    (local $len i32)
    (local $cnt i32)

    (local.set $code (i32.const 0))
    (local.set $first (i32.const 0))
    (local.set $index (i32.const 0))
    (local.set $len (i32.const 1))

    (block $not_found
      (loop $lp
        (br_if $not_found (i32.gt_u (local.get $len) (i32.const 15)))
        (local.set $code (i32.or (i32.shl (local.get $code) (i32.const 1)) (call $read_bit)))
        (local.set $cnt (i32.load (i32.add (local.get $tbl_base) (i32.shl (local.get $len) (i32.const 2)))))
        (if (i32.lt_s (i32.sub (local.get $code) (local.get $cnt)) (local.get $first))
          (then
            (return
              (i32.load16_u
                (i32.add
                  (i32.add (local.get $tbl_base) (i32.const 64))
                  (i32.shl (i32.add (local.get $index) (i32.sub (local.get $code) (local.get $first))) (i32.const 1))
                )
              )
            )
          )
        )
        (local.set $index (i32.add (local.get $index) (local.get $cnt)))
        (local.set $first (i32.shl (i32.add (local.get $first) (local.get $cnt)) (i32.const 1)))
        (local.set $len (i32.add (local.get $len) (i32.const 1)))
        (br $lp)
      )
    )
    (throw $err_bad_symbol (local.get $code))
  )

  ;; ==========================================================================
  ;; Build RFC 1951 Fixed Huffman Tables (BTYPE=01)
  ;; ==========================================================================
  (func $build_fixed_tables
    (local $i i32)
    ;; Lit/len lengths: 0..143=8, 144..255=9, 256..279=7, 280..287=8
    (memory.fill (global.get $SCRATCH_LENS) (i32.const 8) (i32.const 144))
    (memory.fill (i32.add (global.get $SCRATCH_LENS) (i32.const 144)) (i32.const 9) (i32.const 112))
    (memory.fill (i32.add (global.get $SCRATCH_LENS) (i32.const 256)) (i32.const 7) (i32.const 24))
    (memory.fill (i32.add (global.get $SCRATCH_LENS) (i32.const 280)) (i32.const 8) (i32.const 8))
    (call $build_huff (global.get $TBL_LIT) (global.get $SCRATCH_LENS) (i32.const 288))
    ;; Distance lengths: 0..31=5
    (memory.fill (global.get $SCRATCH_LENS) (i32.const 5) (i32.const 32))
    (call $build_huff (global.get $TBL_DIST) (global.get $SCRATCH_LENS) (i32.const 32))
  )

  ;; ==========================================================================
  ;; Parse & Build RFC 1951 Dynamic Huffman Tables (BTYPE=10)
  ;; ==========================================================================
  (func $build_dynamic_tables
    (local $hlit i32)
    (local $hdist i32)
    (local $hclen i32)
    (local $i i32)
    (local $total i32)
    (local $sym i32)
    (local $rep i32)
    (local $val i32)

    (local.set $hlit  (i32.add (call $read_bits (i32.const 5)) (i32.const 257)))
    (local.set $hdist (i32.add (call $read_bits (i32.const 5)) (i32.const 1)))
    (local.set $hclen (i32.add (call $read_bits (i32.const 4)) (i32.const 4)))

    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.gt_u (local.get $hlit) (i32.const 286))
                (i32.gt_u (local.get $hdist) (i32.const 30)))
      (then (throw $err_huffman_tree (local.get $hlit)))
    )

    ;; Read code-length alphabet lengths in RFC 1951 order
    (memory.fill (global.get $SCRATCH_LENS) (i32.const 0) (i32.const 19))
    (local.set $i (i32.const 0))
    (block $cl_done
      (loop $cl_lp
        (br_if $cl_done (i32.ge_u (local.get $i) (local.get $hclen)))
        (i32.store8
          (i32.add (global.get $SCRATCH_LENS) (i32.load8_u (i32.add (i32.const 1216) (local.get $i))))
          (call $read_bits (i32.const 3))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $cl_lp)
      )
    )
    (call $build_huff (global.get $TBL_CL) (global.get $SCRATCH_LENS) (i32.const 19))

    ;; Decode HLIT + HDIST code lengths with RLE symbols 16, 17, 18
    (local.set $total (i32.add (local.get $hlit) (local.get $hdist)))
    (local.set $i (i32.const 0))
    (block $dl_done
      (loop $dl_lp
        (br_if $dl_done (i32.ge_u (local.get $i) (local.get $total)))
        (local.set $sym (call $decode_huff (global.get $TBL_CL)))
        (@metadata.code.branch_hint "\01")
        (if (i32.lt_u (local.get $sym) (i32.const 16))
          (then
            (i32.store8 (i32.add (global.get $SCRATCH_LENS) (local.get $i)) (local.get $sym))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
          )
          (else
            (if (i32.eq (local.get $sym) (i32.const 16))
              (then
                (@metadata.code.branch_hint "\00")
                (if (i32.eqz (local.get $i))
                  (then (throw $err_huffman_tree (i32.const 16)))
                )
                (local.set $val (i32.load8_u (i32.add (global.get $SCRATCH_LENS) (i32.sub (local.get $i) (i32.const 1)))))
                (local.set $rep (i32.add (call $read_bits (i32.const 2)) (i32.const 3)))
              )
              (else
                (local.set $val (i32.const 0))
                (if (i32.eq (local.get $sym) (i32.const 17))
                  (then (local.set $rep (i32.add (call $read_bits (i32.const 3)) (i32.const 3))))
                  (else (local.set $rep (i32.add (call $read_bits (i32.const 7)) (i32.const 11))))
                )
              )
            )
            (@metadata.code.branch_hint "\00")
            (if (i32.gt_u (i32.add (local.get $i) (local.get $rep)) (local.get $total))
              (then (throw $err_huffman_tree (local.get $rep)))
            )
            (memory.fill (i32.add (global.get $SCRATCH_LENS) (local.get $i)) (local.get $val) (local.get $rep))
            (local.set $i (i32.add (local.get $i) (local.get $rep)))
          )
        )
        (br $dl_lp)
      )
    )

    ;; EOB symbol 256 must have non-zero code length
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (i32.load8_u (i32.add (global.get $SCRATCH_LENS) (i32.const 256))))
      (then (throw $err_huffman_tree (i32.const 256)))
    )
    (call $build_huff (global.get $TBL_LIT) (global.get $SCRATCH_LENS) (local.get $hlit))
    (call $build_huff (global.get $TBL_DIST) (i32.add (global.get $SCRATCH_LENS) (local.get $hlit)) (local.get $hdist))
  )

  ;; ==========================================================================
  ;; Inflate Stored Block (BTYPE=00)
  ;; ==========================================================================
  (func $inflate_stored
    (local $len i32)
    (local $nlen i32)
    (call $align_byte)
    (local.set $len (i32.or (call $read_byte_aligned) (i32.shl (call $read_byte_aligned) (i32.const 8))))
    (local.set $nlen (i32.or (call $read_byte_aligned) (i32.shl (call $read_byte_aligned) (i32.const 8))))
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (i32.and (i32.xor (local.get $len) (local.get $nlen)) (i32.const 65535)) (i32.const 65535))
      (then (throw $err_stored_len (local.get $len) (local.get $nlen)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_u (i32.add (global.get $in_pos) (local.get $len)) (global.get $in_end))
      (then (throw $err_truncated (global.get $in_pos)))
    )
    (memory.copy
      (i32.add (global.get $OUT_BASE) (global.get $out_len))
      (global.get $in_pos)
      (local.get $len)
    )
    (global.set $in_pos (i32.add (global.get $in_pos) (local.get $len)))
    (global.set $out_len (i32.add (global.get $out_len) (local.get $len)))
  )

  ;; ==========================================================================
  ;; Inflate Huffman Block (BTYPE=01 or BTYPE=10) - Zero Error Return Plumbing!
  ;; ==========================================================================
  (func $inflate_huff_block
    (local $sym i32)
    (local $mlen i32)
    (local $dsym i32)
    (local $dist i32)
    (local $eb i32)
    (local $pos i32)
    (local $src i32)

    (block $eob
      (loop $lp
        (local.set $sym (call $decode_huff (global.get $TBL_LIT)))
        ;; Fast path: literal byte < 256
        (@metadata.code.branch_hint "\01")
        (if (i32.lt_u (local.get $sym) (i32.const 256))
          (then
            (local.set $pos (global.get $out_len))
            (i32.store8 (i32.add (global.get $OUT_BASE) (local.get $pos)) (local.get $sym))
            (global.set $out_len (i32.add (local.get $pos) (i32.const 1)))
            (br $lp)
          )
        )
        ;; End-of-block symbol 256
        (br_if $eob (i32.eq (local.get $sym) (i32.const 256)))

        ;; Validate length symbol <= 285
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (local.get $sym) (i32.const 285))
          (then (throw $err_bad_symbol (local.get $sym)))
        )

        ;; Decode match length = len_base[sym - 257] + extra bits
        (local.set $sym (i32.sub (local.get $sym) (i32.const 257)))
        (local.set $mlen (i32.load16_u (i32.add (i32.const 1024) (i32.shl (local.get $sym) (i32.const 1)))))
        (local.set $eb (i32.load8_u (i32.add (i32.const 1088) (local.get $sym))))
        (if (local.get $eb)
          (then (local.set $mlen (i32.add (local.get $mlen) (call $read_bits (local.get $eb)))))
        )

        ;; Decode distance symbol <= 29
        (local.set $dsym (call $decode_huff (global.get $TBL_DIST)))
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (local.get $dsym) (i32.const 29))
          (then (throw $err_bad_symbol (i32.add (i32.const 1000) (local.get $dsym))))
        )

        (local.set $dist (i32.load16_u (i32.add (i32.const 1120) (i32.shl (local.get $dsym) (i32.const 1)))))
        (local.set $eb (i32.load8_u (i32.add (i32.const 1184) (local.get $dsym))))
        (if (local.get $eb)
          (then (local.set $dist (i32.add (local.get $dist) (call $read_bits (local.get $eb)))))
        )

        ;; Fail-fast lookback distance bounds check (throws $err_bad_distance!)
        (local.set $pos (global.get $out_len))
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (local.get $dist) (local.get $pos))
          (then (throw $err_bad_distance (local.get $dist) (local.get $pos)))
        )

        ;; Byte-by-byte LZ77 match copy (handles overlapping RLE distances like dist=1)
        (local.set $src (i32.sub (local.get $pos) (local.get $dist)))
        (block $cp_done
          (loop $cp
            (@metadata.code.branch_hint "\00")
            (br_if $cp_done (i32.eqz (local.get $mlen)))
            (i32.store8
              (i32.add (global.get $OUT_BASE) (local.get $pos))
              (i32.load8_u (i32.add (global.get $OUT_BASE) (local.get $src)))
            )
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (local.set $src (i32.add (local.get $src) (i32.const 1)))
            (local.set $mlen (i32.sub (local.get $mlen) (i32.const 1)))
            (br $cp)
          )
        )
        (global.set $out_len (local.get $pos))
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Top-Level RFC 1951 Inflate Stream Decoder
  ;; ==========================================================================
  (func $inflate_stream (param $ptr i32) (param $len i32) (result i32)
    (local $bfinal i32)
    (local $btype i32)

    (global.set $in_pos (local.get $ptr))
    (global.set $in_end (i32.add (local.get $ptr) (local.get $len)))
    (global.set $bitbuf (i32.const 0))
    (global.set $bitcnt (i32.const 0))
    (global.set $out_len (i32.const 0))

    (block $done
      (loop $blk
        (local.set $bfinal (call $read_bit))
        (local.set $btype (call $read_bits (i32.const 2)))
        (if (i32.eqz (local.get $btype))
          (then (call $inflate_stored))
          (else
            (if (i32.eq (local.get $btype) (i32.const 1))
              (then
                (call $build_fixed_tables)
                (call $inflate_huff_block)
              )
              (else
                (@metadata.code.branch_hint "\01")
                (if (i32.eq (local.get $btype) (i32.const 2))
                  (then
                    (call $build_dynamic_tables)
                    (call $inflate_huff_block)
                  )
                  (else
                    (throw $err_bad_btype (local.get $btype))
                  )
                )
              )
            )
          )
        )
        (br_if $done (local.get $bfinal))
        (br $blk)
      )
    )
    (global.get $out_len)
  )

  ;; Intermediate auditing wrapper exercising Wasm 3.0 catch_ref + throw_ref
  (func $inflate_audited (param $ptr i32) (param $len i32) (result i32)
    (local $ex exnref)
    (local $d i32)
    (local $p i32)
    (block $on_dist (result i32 i32 exnref)
      (try_table (result i32) (catch_ref $err_bad_distance $on_dist)
        (call $inflate_stream (local.get $ptr) (local.get $len))
      )
      (return)
    )
    (local.set $ex)
    (local.set $p)
    (local.set $d)
    (global.set $rethrows (i32.add (global.get $rethrows) (i32.const 1)))
    (throw_ref (local.get $ex))
  )

  ;; FNV-1a 32-bit hash over decompressed output
  (func $fnv32_out (param $len i32) (result i32)
    (local $h i32)
    (local $i i32)
    (local.set $h (i32.const -2128831035)) ;; 2166136261
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i32.mul
            (i32.xor (local.get $h) (i32.load8_u (i32.add (global.get $OUT_BASE) (local.get $i))))
            (i32.const 16777619)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; Run one stream under full Wasm 3.0 try_table exception dispatch.
  ;; Returns (tag_id << 24) ^ payload_hash, where tag_id=0 means clean inflate!
  (func $run_case (param $ptr i32) (param $len i32) (result i32)
    (local $out_n i32)
    (local $a i32)
    (local $b i32)

    (block $on_tree (result i32)
      (block $on_trunc (result i32)
        (block $on_dist (result i32 i32)
          (block $on_sym (result i32)
            (block $on_slen (result i32 i32)
              (block $on_btype (result i32)
                (try_table
                  (catch $err_bad_btype    $on_btype)
                  (catch $err_stored_len   $on_slen)
                  (catch $err_bad_symbol   $on_sym)
                  (catch $err_bad_distance $on_dist)
                  (catch $err_truncated    $on_trunc)
                  (catch $err_huffman_tree $on_tree)
                  (local.set $out_n (call $inflate_audited (local.get $ptr) (local.get $len)))
                  (return (call $fnv32_out (local.get $out_n)))
                )
                (unreachable)
              )
              ;; tag 1: bad_btype
              (local.set $a)
              (return (i32.or (i32.const 0x11000000) (i32.and (local.get $a) (i32.const 0x00FFFFFF))))
            )
            ;; tag 2: stored_len (len, nlen)
            (local.set $b) (local.set $a)
            (return (i32.or (i32.const 0x22000000)
              (i32.and (i32.xor (i32.shl (local.get $a) (i32.const 8)) (local.get $b)) (i32.const 0x00FFFFFF))))
          )
          ;; tag 3: bad_symbol
          (local.set $a)
          (return (i32.or (i32.const 0x33000000) (i32.and (local.get $a) (i32.const 0x00FFFFFF))))
        )
        ;; tag 4: bad_distance (dist, pos)
        (local.set $b) (local.set $a)
        (return (i32.or (i32.const 0x44000000)
          (i32.and (i32.xor (i32.shl (local.get $a) (i32.const 4)) (local.get $b)) (i32.const 0x00FFFFFF))))
      )
      ;; tag 5: truncated
      (local.set $a)
      (return (i32.or (i32.const 0x55000000) (i32.and (local.get $a) (i32.const 0x00FFFFFF))))
    )
    ;; tag 6: huffman_tree
    (local.set $a)
    (i32.or (i32.const 0x66000000) (i32.and (local.get $a) (i32.const 0x00FFFFFF)))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure & Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $round i32)
    (local $acc i32)
    (local $r i32)

    (global.set $rethrows (i32.const 0))
    (local.set $acc (i32.const -2128831035))
    (local.set $round (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $round) (i32.const 80)))

        ;; Stream 0: valid stored block (expected fnv32 = 862537680)
        (local.set $r (call $run_case (i32.const 0) (i32.const 58)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $r) (i32.const 862537680)) (then (return (i32.const 0xDEAD0000))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 1: valid fixed Huffman (expected fnv32 = 742172897)
        (local.set $r (call $run_case (i32.const 64) (i32.const 58)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $r) (i32.const 742172897)) (then (return (i32.const 0xDEAD0001))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 2: valid dynamic Huffman (expected fnv32 = 518603571)
        (local.set $r (call $run_case (i32.const 128) (i32.const 208)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $r) (i32.const 518603571)) (then (return (i32.const 0xDEAD0002))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 3: valid multi-block Fixed+Stored+Fixed (expected fnv32 = 1945113022)
        (local.set $r (call $run_case (i32.const 352) (i32.const 54)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $r) (i32.const 1945113022)) (then (return (i32.const 0xDEAD0003))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 4: corrupt BTYPE=3 (expected tag 0x11xxxxxx)
        (local.set $r (call $run_case (i32.const 416) (i32.const 2)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (i32.and (local.get $r) (i32.const 0xFF000000)) (i32.const 0x11000000)) (then (return (i32.const 0xDEAD0004))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 5: corrupt stored NLEN (expected tag 0x22xxxxxx)
        (local.set $r (call $run_case (i32.const 432) (i32.const 10)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (i32.and (local.get $r) (i32.const 0xFF000000)) (i32.const 0x22000000)) (then (return (i32.const 0xDEAD0005))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 6: corrupt truncated stream (expected tag 0x55xxxxxx)
        (local.set $r (call $run_case (i32.const 448) (i32.const 6)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (i32.and (local.get $r) (i32.const 0xFF000000)) (i32.const 0x55000000)) (then (return (i32.const 0xDEAD0006))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 7: corrupt symbol 286 (expected tag 0x33xxxxxx)
        (local.set $r (call $run_case (i32.const 464) (i32.const 2)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (i32.and (local.get $r) (i32.const 0xFF000000)) (i32.const 0x33000000)) (then (return (i32.const 0xDEAD0007))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 8: corrupt distance > out_pos (expected tag 0x44xxxxxx + rethrown via throw_ref)
        (local.set $r (call $run_case (i32.const 480) (i32.const 3)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (i32.and (local.get $r) (i32.const 0xFF000000)) (i32.const 0x44000000)) (then (return (i32.const 0xDEAD0008))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        ;; Stream 9: corrupt oversubscribed dynamic Huffman (expected tag 0x66xxxxxx)
        (local.set $r (call $run_case (i32.const 496) (i32.const 4)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (i32.and (local.get $r) (i32.const 0xFF000000)) (i32.const 0x66000000)) (then (return (i32.const 0xDEAD0009))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $r)) (i32.const 16777619)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $lp)
      )
    )

    ;; Verify catch_ref/throw_ref fired on all 80 rounds
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (global.get $rethrows) (i32.const 80)) (then (return (i32.const 0xDEAD000A))))

    (i32.mul (i32.xor (local.get $acc) (global.get $rethrows)) (i32.const 16777619))
  )
)
