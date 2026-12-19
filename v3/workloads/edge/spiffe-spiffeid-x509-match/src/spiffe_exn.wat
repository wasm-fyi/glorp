(module
  (import "env" "memory" (memory $m0 1))

  ;; Wasm 3.0 Exception Tag for SPIFFE ID URI specification violations
  ;; err_code:
  ;;   1 = length out of range (< 10 or > 2048)
  ;;   2 = invalid scheme (must be exact lowercase "spiffe://")
  ;;   3 = invalid trust-domain character / port / userinfo
  ;;   4 = empty trust domain or > 255 bytes
  ;;   5 = path traversal ("." or "..") or empty segment ("//")
  ;;   6 = invalid path character / query / fragment / trailing slash
  (tag $exn_spiffe_bad (param i32 i32))

  (global $exn_count (mut i32) (i32.const 0))

  (func (export "spiffe_exn_reset")
    (global.set $exn_count (i32.const 0))
  )

  (func (export "spiffe_exn_count") (result i32)
    (global.get $exn_count)
  )

  ;; Strict SPIFFE ID URI validator returning multivalue (status, domain_len, path_off)
  (func $parse_spiffe_strict (param $ptr i32) (param $len i32) (result i32 i32 i32)
    (local $i i32)
    (local $c i32)
    (local $domain_len i32)
    (local $path_off i32)
    (local $seg_len i32)
    (local $dot_count i32)

    ;; Check length 10..2048
    (if (i32.or (i32.lt_s (local.get $len) (i32.const 10))
                (i32.gt_s (local.get $len) (i32.const 2048)))
      (then (throw $exn_spiffe_bad (i32.const 1) (local.get $len)))
    )

    ;; Check exact "spiffe://" (9 bytes)
    (if (i32.or (i32.ne (i32.load8_s $m0 (local.get $ptr)) (i32.const 0x73)) ;; s
        (i32.or (i32.ne (i32.load8_s $m0 (i32.add (local.get $ptr) (i32.const 1))) (i32.const 0x70)) ;; p
        (i32.or (i32.ne (i32.load8_s $m0 (i32.add (local.get $ptr) (i32.const 2))) (i32.const 0x69)) ;; i
        (i32.or (i32.ne (i32.load8_s $m0 (i32.add (local.get $ptr) (i32.const 3))) (i32.const 0x66)) ;; f
        (i32.or (i32.ne (i32.load8_s $m0 (i32.add (local.get $ptr) (i32.const 4))) (i32.const 0x66)) ;; f
        (i32.or (i32.ne (i32.load8_s $m0 (i32.add (local.get $ptr) (i32.const 5))) (i32.const 0x65)) ;; e
        (i32.or (i32.ne (i32.load8_s $m0 (i32.add (local.get $ptr) (i32.const 6))) (i32.const 0x3a)) ;; :
        (i32.or (i32.ne (i32.load8_s $m0 (i32.add (local.get $ptr) (i32.const 7))) (i32.const 0x2f)) ;; /
                (i32.ne (i32.load8_s $m0 (i32.add (local.get $ptr) (i32.const 8))) (i32.const 0x2f)))))))))) ;; /
      (then (throw $exn_spiffe_bad (i32.const 2) (i32.const 0)))
    )

    ;; Parse trust domain: [9 .. first '/')
    (local.set $i (i32.const 9))
    (block $dom_done
      (loop $dom_lp
        (br_if $dom_done (i32.ge_s (local.get $i) (local.get $len)))
        (local.set $c (i32.load8_s $m0 (i32.add (local.get $ptr) (local.get $i))))
        (br_if $dom_done (i32.eq (local.get $c) (i32.const 0x2f))) ;; '/'
        ;; Allowed trust-domain chars: [a-z0-9._-]
        (if (i32.eqz
              (i32.or (i32.and (i32.ge_s (local.get $c) (i32.const 0x61)) (i32.le_s (local.get $c) (i32.const 0x7a)))
              (i32.or (i32.and (i32.ge_s (local.get $c) (i32.const 0x30)) (i32.le_s (local.get $c) (i32.const 0x39)))
              (i32.or (i32.eq (local.get $c) (i32.const 0x2e))
              (i32.or (i32.eq (local.get $c) (i32.const 0x5f))
                      (i32.eq (local.get $c) (i32.const 0x2d)))))))
          (then (throw $exn_spiffe_bad (i32.const 3) (local.get $i)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $dom_lp)
      )
    )

    (local.set $domain_len (i32.sub (local.get $i) (i32.const 9)))
    (if (i32.or (i32.le_s (local.get $domain_len) (i32.const 0))
                (i32.gt_s (local.get $domain_len) (i32.const 255)))
      (then (throw $exn_spiffe_bad (i32.const 4) (local.get $domain_len)))
    )

    ;; Optional path: if at end, valid bare trust-domain SPIFFE ID?
    ;; SPIFFE workloads require non-empty path starting with '/' (or if $i == $len, path_off = $len)
    (local.set $path_off (local.get $i))
    (if (i32.eq (local.get $i) (local.get $len))
      (then (return (i32.const 0) (local.get $domain_len) (local.get $path_off)))
    )

    ;; Path starts with '/' at $i; advance past first '/'
    (local.set $i (i32.add (local.get $i) (i32.const 1)))
    (if (i32.eq (local.get $i) (local.get $len))
      ;; Trailing slash only -> invalid
      (then (throw $exn_spiffe_bad (i32.const 6) (local.get $i)))
    )

    (local.set $seg_len (i32.const 0))
    (local.set $dot_count (i32.const 0))
    (loop $path_lp
      (if (i32.lt_s (local.get $i) (local.get $len))
        (then
          (local.set $c (i32.load8_s $m0 (i32.add (local.get $ptr) (local.get $i))))
          (if (i32.eq (local.get $c) (i32.const 0x2f)) ;; '/'
            (then
              ;; Empty segment "//" or "." or ".."
              (if (i32.eqz (local.get $seg_len))
                (then (throw $exn_spiffe_bad (i32.const 5) (local.get $i)))
              )
              (if (i32.and (i32.eq (local.get $seg_len) (local.get $dot_count))
                           (i32.le_s (local.get $seg_len) (i32.const 2)))
                (then (throw $exn_spiffe_bad (i32.const 5) (local.get $i)))
              )
              (local.set $seg_len (i32.const 0))
              (local.set $dot_count (i32.const 0))
            )
            (else
              ;; Valid path segment char: [a-zA-Z0-9._-]
              (if (i32.eqz
                    (i32.or (i32.and (i32.ge_s (local.get $c) (i32.const 0x61)) (i32.le_s (local.get $c) (i32.const 0x7a)))
                    (i32.or (i32.and (i32.ge_s (local.get $c) (i32.const 0x41)) (i32.le_s (local.get $c) (i32.const 0x5a)))
                    (i32.or (i32.and (i32.ge_s (local.get $c) (i32.const 0x30)) (i32.le_s (local.get $c) (i32.const 0x39)))
                    (i32.or (i32.eq (local.get $c) (i32.const 0x2e))
                    (i32.or (i32.eq (local.get $c) (i32.const 0x5f))
                            (i32.eq (local.get $c) (i32.const 0x2d))))))))
                (then (throw $exn_spiffe_bad (i32.const 6) (local.get $i)))
              )
              (local.set $seg_len (i32.add (local.get $seg_len) (i32.const 1)))
              (if (i32.eq (local.get $c) (i32.const 0x2e))
                (then (local.set $dot_count (i32.add (local.get $dot_count) (i32.const 1))))
              )
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $path_lp)
        )
      )
    )

    ;; Final segment check (reject trailing '/' or '.' or '..')
    (if (i32.eqz (local.get $seg_len))
      (then (throw $exn_spiffe_bad (i32.const 6) (local.get $len)))
    )
    (if (i32.and (i32.eq (local.get $seg_len) (local.get $dot_count))
                 (i32.le_s (local.get $seg_len) (i32.const 2)))
      (then (throw $exn_spiffe_bad (i32.const 5) (local.get $len)))
    )

    (i32.const 0)
    (local.get $domain_len)
    (local.get $path_off)
  )

  ;; Exported C-callable wrapper using Wasm 3.0 try_table + multivalue
  (func (export "spiffe_validate_uri") (param $ptr i32) (param $len i32) (param $out_ptr i32) (result i32)
    (local $st i32)
    (local $dlen i32)
    (local $poff i32)
    (local $code i32)
    (local $detail i32)
    (block $on_err (result i32 i32)
      (try_table (result i32 i32 i32)
        (catch $exn_spiffe_bad $on_err)
        (call $parse_spiffe_strict (local.get $ptr) (local.get $len))
      )
      (local.set $poff)
      (local.set $dlen)
      (local.set $st)
      (i32.store $m0 (local.get $out_ptr) (local.get $dlen))
      (i32.store $m0 (i32.add (local.get $out_ptr) (i32.const 4)) (local.get $poff))
      (return (local.get $st))
    )
    (local.set $detail)
    (local.set $code)
    (global.set $exn_count (i32.add (global.get $exn_count) (i32.const 1)))
    (i32.store $m0 (local.get $out_ptr) (local.get $detail))
    (i32.store $m0 (i32.add (local.get $out_ptr) (i32.const 4)) (i32.const 0))
    (i32.sub (i32.const 0) (local.get $code))
  )
)
