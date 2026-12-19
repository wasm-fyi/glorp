(module
  (import "main" "memory" (memory $m0 1))
  ;; Dedicated Wasm 3.0 multi-memory segment storing factor-end-aligned LZ-End phrase table:
  ;; Phrase entry layout (16 bytes per phrase):
  ;;   +0: u32 src_phrase (0xFFFFFFFF if len == 0)
  ;;   +4: u32 len        (copied prefix length from end of src_phrase)
  ;;   +8: u32 end_pos    (text index of trailing literal char)
  ;;   +12: u32 next_char (trailing literal byte in low 8 bits)
  (memory $phrase_mem 4)

  (func (export "pm_reset") (param $bytes i32)
    (memory.fill $phrase_mem (i32.const 0) (i32.const 0) (local.get $bytes))
  )

  (func (export "pm_write_phrase")
    (param $idx i32) (param $src_phrase i32) (param $len i32) (param $end_pos i32) (param $ch i32)
    (local $base i32)
    (local.set $base (i32.shl (local.get $idx) (i32.const 4)))
    (i32.store $phrase_mem (local.get $base) (local.get $src_phrase))
    (i32.store $phrase_mem (i32.add (local.get $base) (i32.const 4)) (local.get $len))
    (i32.store $phrase_mem (i32.add (local.get $base) (i32.const 8)) (local.get $end_pos))
    (i32.store $phrase_mem (i32.add (local.get $base) (i32.const 12)) (local.get $ch))
  )

  ;; Read 16-byte phrase record from $phrase_mem into main linear memory pointer `out_ptr`
  (func (export "pm_read_phrase") (param $idx i32) (param $out_ptr i32)
    (local $base i32)
    (local.set $base (i32.shl (local.get $idx) (i32.const 4)))
    (i32.store $m0 (local.get $out_ptr) (i32.load $phrase_mem (local.get $base)))
    (i32.store $m0 (i32.add (local.get $out_ptr) (i32.const 4)) (i32.load $phrase_mem (i32.add (local.get $base) (i32.const 4))))
    (i32.store $m0 (i32.add (local.get $out_ptr) (i32.const 8)) (i32.load $phrase_mem (i32.add (local.get $base) (i32.const 8))))
    (i32.store $m0 (i32.add (local.get $out_ptr) (i32.const 12)) (i32.load $phrase_mem (i32.add (local.get $base) (i32.const 12))))
  )

  ;; Binary search in isolated $phrase_mem for the phrase covering text position `pos`:
  ;; smallest phrase index p with phrase[p].end_pos >= pos.
  (func (export "pm_find_phrase_for_pos") (param $num_phrases i32) (param $pos i32) (result i32)
    (local $lo i32)
    (local $hi i32)
    (local $mid i32)
    (local $endp i32)
    (local.set $lo (i32.const 0))
    (local.set $hi (local.get $num_phrases))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $lo) (local.get $hi)))
        (local.set $mid (i32.shr_u (i32.add (local.get $lo) (local.get $hi)) (i32.const 1)))
        (local.set $endp (i32.load $phrase_mem (i32.add (i32.shl (local.get $mid) (i32.const 4)) (i32.const 8))))
        (if (i32.lt_u (local.get $endp) (local.get $pos))
          (then (local.set $lo (i32.add (local.get $mid) (i32.const 1))))
          (else (local.set $hi (local.get $mid)))
        )
        (br $lp)
      )
    )
    (local.get $lo)
  )
)
