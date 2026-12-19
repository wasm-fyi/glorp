(module
  (import "env" "memory" (memory $mem0 1))

  ;; Tail-recursive + branch-hinted conserved CDR3 Cysteine (TGT/TGC) &
  ;; Phenylalanine-Glycine (TTTGG*/TTCGG*) 6-mer anchor scanner over ASCII DNA bytes.
  ;; Scans mem0[ptr + i .. ptr + len - 6] for V-end Cys104 or J-start Phe118-Gly119.
  ;; Returns packed i32: (cys_pos << 16) | (fg_pos & 0xFFFF), or -1 if missing.
  ;; Rare motif matches get branch_hint "\00"; common non-match loop continuation gets "\01".
  (func $scan_step (param $ptr i32) (param $i i32) (param $limit i32)
                   (param $cys_pos i32) (param $fg_pos i32) (result i32)
    (local $b0 i32)
    (local $b1 i32)
    (local $b2 i32)
    (local $b3 i32)
    (local $b4 i32)
    (local $base i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (local.get $i) (local.get $limit))
      (then
        (if (i32.and (i32.ge_s (local.get $cys_pos) (i32.const 0))
                     (i32.gt_s (local.get $fg_pos) (local.get $cys_pos)))
          (then
            (return (i32.or (i32.shl (local.get $cys_pos) (i32.const 16))
                            (i32.and (local.get $fg_pos) (i32.const 65535))))
          )
        )
        (return (i32.const -1))
      )
    )

    (local.set $base (i32.add (local.get $ptr) (local.get $i)))
    (local.set $b0 (i32.load8_s (local.get $base)))
    (local.set $b1 (i32.load8_s (i32.add (local.get $base) (i32.const 1))))
    (local.set $b2 (i32.load8_s (i32.add (local.get $base) (i32.const 2))))

    ;; Check Cys104 codon TGT or TGC (rare hit -> "\00")
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $cys_pos) (i32.const 0))
      (then
        (@metadata.code.branch_hint "\00")
        (if (i32.and
              (i32.and (i32.eq (local.get $b0) (i32.const 84))  ;; 'T'
                       (i32.eq (local.get $b1) (i32.const 71))) ;; 'G'
              (i32.or  (i32.eq (local.get $b2) (i32.const 84))  ;; 'T'
                       (i32.eq (local.get $b2) (i32.const 67)))) ;; 'C'
          (then
            (local.set $cys_pos (local.get $i))
          )
        )
      )
    )

    ;; Check Phe118-Gly119 motif: TT[TC]GG (rare hit -> "\00")
    (@metadata.code.branch_hint "\00")
    (if (i32.and
          (i32.ge_s (local.get $cys_pos) (i32.const 0))
          (i32.le_s (i32.add (local.get $i) (i32.const 5)) (local.get $limit)))
      (then
        (local.set $b3 (i32.load8_s (i32.add (local.get $base) (i32.const 3))))
        (local.set $b4 (i32.load8_s (i32.add (local.get $base) (i32.const 4))))
        (@metadata.code.branch_hint "\00")
        (if (i32.and
              (i32.and (i32.eq (local.get $b0) (i32.const 84))  ;; 'T'
                       (i32.eq (local.get $b1) (i32.const 84))) ;; 'T'
              (i32.and
                (i32.or (i32.eq (local.get $b2) (i32.const 84)) ;; 'T'
                        (i32.eq (local.get $b2) (i32.const 67))) ;; 'C'
                (i32.and (i32.eq (local.get $b3) (i32.const 71)) ;; 'G'
                         (i32.eq (local.get $b4) (i32.const 71))))) ;; 'G'
          (then
            ;; Only accept in-frame or near-frame FG after Cys104
            (if (i32.gt_s (local.get $i) (i32.add (local.get $cys_pos) (i32.const 12)))
              (then
                (local.set $fg_pos (local.get $i))
              )
            )
          )
        )
      )
    )

    ;; Continue scanning with tail-call
    (return_call $scan_step
      (local.get $ptr)
      (i32.add (local.get $i) (i32.const 1))
      (local.get $limit)
      (local.get $cys_pos)
      (local.get $fg_pos))
  )

  (func (export "cdr3_scan_cys_fg_hinted") (param $ptr i32) (param $len i32) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $len) (i32.const 18))
      (then (return (i32.const -1)))
    )
    (return_call $scan_step
      (local.get $ptr)
      (i32.const 0)
      (i32.sub (local.get $len) (i32.const 3))
      (i32.const -1)
      (i32.const -1))
  )
)
