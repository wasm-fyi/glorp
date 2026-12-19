(module
  ;; ==========================================================================
  ;; Compiled Multi-Pattern Regex DFA Engine via Tail-Call Indirect Dispatch
  ;;
  ;; 36 compiled DFA state functions (URL, Email, SemVer 2.0) stored in a
  ;; Wasm 3.0 typed function reference table `(table $dfa_states 36 (ref null $state_fn))`.
  ;; Every character transition jumps directly to the next state function using
  ;; `return_call_indirect`, while pattern entrypoints dispatch via `call_ref`.
  ;; ==========================================================================

  (type $state_fn (func (param i32 i32 i32) (result i32)))

  (memory $mem 4)

  ;; ==========================================================================
  ;; Character Class Lookup Table at memory[0..255]
  ;;   bit 0 (  1): digit 0-9
  ;;   bit 1 (  2): lower a-z
  ;;   bit 2 (  4): upper A-Z
  ;;   bit 3 (  8): '-'
  ;;   bit 4 ( 16): '_'
  ;;   bit 5 ( 32): '.'
  ;;   bit 6 ( 64): URL path/query safe extras (~ % /)
  ;;   bit 7 (128): URL query/email extras (& = +)
  ;; ==========================================================================
  ;; Initialized dynamically once per benchmark call into memory[0..255]
  ;; Scratch string buffer at memory[1024..2047]
  ;; Embedded dictionary tokens at memory[4096..]
  (data (i32.const 4096)
    "https\00http\00ftp\00api\00cdn\00edge\00auth\00metrics\00wasm\00"
    "example\00glorp\00cloudflare\00github\00rust-lang\00postgres\00"
    "com\00org\00dev\00io\00fyi\00net\00"
    "v1/users\00v2/items/42\00assets/main.wasm\00api/v3/query\00"
    "page=1&limit=50\00sort=desc&fmt=json\00token=a9f0-3c\00"
    "alice\00bob.smith\00dev_ops\00release+bot\00bad..user\00"
    "alpha.1\00beta.23\00rc.0\00build.20261218\00sha.deadbeef\00"
  )

  ;; Typed function reference tables (Wasm 3.0 typed-function-references)
  (table $dfa_states 36 (ref null $state_fn))
  (elem (table $dfa_states) (i32.const 0) (ref null $state_fn)
    (ref.func $st_reject)
    ;; DFA 0: URL (states 1..16)
    (ref.func $url_s0)
    (ref.func $url_s1)
    (ref.func $url_s2)
    (ref.func $url_s3)
    (ref.func $url_s4)
    (ref.func $url_s5)
    (ref.func $url_s6)
    (ref.func $url_s7)
    (ref.func $url_s8)
    (ref.func $url_s9)
    (ref.func $url_s10)
    (ref.func $url_s11)
    (ref.func $url_s12)
    (ref.func $url_s15)
    (ref.func $url_s13)
    (ref.func $url_s14)
    ;; DFA 1: Email (states 17..23)
    (ref.func $em_s0)
    (ref.func $em_s1)
    (ref.func $em_s2)
    (ref.func $em_s3)
    (ref.func $em_s4)
    (ref.func $em_s5)
    (ref.func $em_s6)
    ;; DFA 2: SemVer 2.0 (states 24..35)
    (ref.func $sv_s0)
    (ref.func $sv_s1)
    (ref.func $sv_s2)
    (ref.func $sv_s3)
    (ref.func $sv_s4)
    (ref.func $sv_s5)
    (ref.func $sv_s6)
    (ref.func $sv_s7)
    (ref.func $sv_s8)
    (ref.func $sv_s9)
    (ref.func $sv_s10)
    (ref.func $sv_s11)
  )

  (table $dfa_entry 3 (ref null $state_fn))
  (elem (table $dfa_entry) (i32.const 0) (ref null $state_fn)
    (ref.func $url_s0)
    (ref.func $em_s0)
    (ref.func $sv_s0)
  )

  ;; ==========================================================================
  ;; Character Class Table Builder
  ;; ==========================================================================
  (func $init_char_classes
    (local $i i32)
    (local $m i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 256)))
        (local.set $m (i32.const 0))
        ;; 0-9 -> bit 0 (1)
        (if (i32.and (i32.ge_u (local.get $i) (i32.const 48)) (i32.le_u (local.get $i) (i32.const 57)))
          (then (local.set $m (i32.or (local.get $m) (i32.const 1)))))
        ;; a-z -> bit 1 (2)
        (if (i32.and (i32.ge_u (local.get $i) (i32.const 97)) (i32.le_u (local.get $i) (i32.const 122)))
          (then (local.set $m (i32.or (local.get $m) (i32.const 2)))))
        ;; A-Z -> bit 2 (4)
        (if (i32.and (i32.ge_u (local.get $i) (i32.const 65)) (i32.le_u (local.get $i) (i32.const 90)))
          (then (local.set $m (i32.or (local.get $m) (i32.const 4)))))
        ;; '-' (45) -> bit 3 (8)
        (if (i32.eq (local.get $i) (i32.const 45))
          (then (local.set $m (i32.or (local.get $m) (i32.const 8)))))
        ;; '_' (95) -> bit 4 (16)
        (if (i32.eq (local.get $i) (i32.const 95))
          (then (local.set $m (i32.or (local.get $m) (i32.const 16)))))
        ;; '.' (46) -> bit 5 (32)
        (if (i32.eq (local.get $i) (i32.const 46))
          (then (local.set $m (i32.or (local.get $m) (i32.const 32)))))
        ;; '~' (126), '%' (37), '/' (47) -> bit 6 (64)
        (if (i32.or (i32.eq (local.get $i) (i32.const 126))
                    (i32.or (i32.eq (local.get $i) (i32.const 37))
                            (i32.eq (local.get $i) (i32.const 47))))
          (then (local.set $m (i32.or (local.get $m) (i32.const 64)))))
        ;; '&' (38), '=' (61), '+' (43) -> bit 7 (128)
        (if (i32.or (i32.eq (local.get $i) (i32.const 38))
                    (i32.or (i32.eq (local.get $i) (i32.const 61))
                            (i32.eq (local.get $i) (i32.const 43))))
          (then (local.set $m (i32.or (local.get $m) (i32.const 128)))))
        (i32.store8 (local.get $i) (local.get $m))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Shared Reject Sink State (index 0)
  ;; ==========================================================================
  (func $st_reject (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; DFA 0: HTTP/HTTPS URL Matcher (states 1..16)
  ;; ^https?://[a-z0-9-]+(\.[a-z0-9-]+)+(:[0-9]{1,5})?(/[A-Za-z0-9._~%-]*)*(\?[A-Za-z0-9._~%&=-]*)?$
  ;; ==========================================================================
  (func $url_s0 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 2) (i32.const 0) (i32.eq (local.get $c) (i32.const 104)))) ;; 'h'
  )

  (func $url_s1 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 3) (i32.const 0) (i32.eq (local.get $c) (i32.const 116)))) ;; 't'
  )

  (func $url_s2 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 4) (i32.const 0) (i32.eq (local.get $c) (i32.const 116)))) ;; 't'
  )

  (func $url_s3 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 5) (i32.const 0) (i32.eq (local.get $c) (i32.const 112)))) ;; 'p'
  )

  (func $url_s4 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $nxt (i32.const 0))
    (if (i32.eq (local.get $c) (i32.const 115)) (then (local.set $nxt (i32.const 6)))) ;; 's' -> s5
    (if (i32.eq (local.get $c) (i32.const 58))  (then (local.set $nxt (i32.const 7)))) ;; ':' -> s6
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  (func $url_s5 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 7) (i32.const 0) (i32.eq (local.get $c) (i32.const 58)))) ;; ':'
  )

  (func $url_s6 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 8) (i32.const 0) (i32.eq (local.get $c) (i32.const 47)))) ;; '/'
  )

  (func $url_s7 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 9) (i32.const 0) (i32.eq (local.get $c) (i32.const 47)))) ;; '/'
  )

  ;; Host label start: [a-z0-9]
  (func $url_s8 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 10) (i32.const 0) (i32.and (local.get $cls) (i32.const 3))))
  )

  ;; First host label body: [a-z0-9-] -> s9 (10), '.' -> s10 (11)
  (func $url_s9 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 11)) (then (local.set $nxt (i32.const 10))))
    (if (i32.eq (local.get $c) (i32.const 46))    (then (local.set $nxt (i32.const 11)))) ;; '.'
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; After dot in host: [a-z0-9] -> s11 (12)
  (func $url_s10 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 12) (i32.const 0) (i32.and (local.get $cls) (i32.const 3))))
  )

  ;; ACCEPT state: TLD / subsequent host label (index 12)
  (func $url_s11 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 11)) (then (local.set $nxt (i32.const 12))))
    (if (i32.eq (local.get $c) (i32.const 46))    (then (local.set $nxt (i32.const 11)))) ;; '.'
    (if (i32.eq (local.get $c) (i32.const 58))    (then (local.set $nxt (i32.const 13)))) ;; ':' -> port
    (if (i32.eq (local.get $c) (i32.const 47))    (then (local.set $nxt (i32.const 15)))) ;; '/' -> path
    (if (i32.eq (local.get $c) (i32.const 63))    (then (local.set $nxt (i32.const 16)))) ;; '?' -> query
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; Port start: expect at least one digit [0-9] -> s15 (14)
  (func $url_s12 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 14) (i32.const 0) (i32.and (local.get $cls) (i32.const 1))))
  )

  ;; ACCEPT state: Port digits (index 14)
  (func $url_s15 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 1)) (then (local.set $nxt (i32.const 14))))
    (if (i32.eq (local.get $c) (i32.const 47))   (then (local.set $nxt (i32.const 15)))) ;; '/'
    (if (i32.eq (local.get $c) (i32.const 63))   (then (local.set $nxt (i32.const 16)))) ;; '?'
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; ACCEPT state: URL path [A-Za-z0-9._~%/-] (index 15)
  (func $url_s13 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 127)) (then (local.set $nxt (i32.const 15))))
    (if (i32.eq (local.get $c) (i32.const 63))     (then (local.set $nxt (i32.const 16)))) ;; '?'
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; ACCEPT state: URL query [A-Za-z0-9._~%&=-] (index 16)
  (func $url_s14 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 16) (i32.const 0)
        (i32.and (i32.ne (local.get $c) (i32.const 47)) (i32.ne (local.get $cls) (i32.const 0)))))
  )

  ;; ==========================================================================
  ;; DFA 1: Email Address Matcher (states 17..23)
  ;; ^[A-Za-z0-9_][A-Za-z0-9_+-]*(\.[A-Za-z0-9_+-]+)*@[a-z0-9-]+(\.[a-z0-9-]+)+$
  ;; ==========================================================================
  (func $em_s0 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 18) (i32.const 0) (i32.and (local.get $cls) (i32.const 23)))) ;; [A-Za-z0-9_]
  )

  (func $em_s1 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.or (i32.and (local.get $cls) (i32.const 31)) (i32.eq (local.get $c) (i32.const 43)))
      (then (local.set $nxt (i32.const 18))))
    (if (i32.eq (local.get $c) (i32.const 46)) (then (local.set $nxt (i32.const 19)))) ;; '.'
    (if (i32.eq (local.get $c) (i32.const 64)) (then (local.set $nxt (i32.const 20)))) ;; '@'
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; After '.' in local part: forbids consecutive ".." or ".@"
  (func $em_s2 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 18) (i32.const 0)
        (i32.or (i32.and (local.get $cls) (i32.const 31)) (i32.eq (local.get $c) (i32.const 43)))))
  )

  ;; Domain label start: [a-z0-9]
  (func $em_s3 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 21) (i32.const 0) (i32.and (local.get $cls) (i32.const 3))))
  )

  ;; First domain label body
  (func $em_s4 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 11)) (then (local.set $nxt (i32.const 21))))
    (if (i32.eq (local.get $c) (i32.const 46))    (then (local.set $nxt (i32.const 22)))) ;; '.'
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; After dot in domain
  (func $em_s5 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 23) (i32.const 0) (i32.and (local.get $cls) (i32.const 3))))
  )

  ;; ACCEPT state: Email TLD / label (index 23)
  (func $em_s6 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 11)) (then (local.set $nxt (i32.const 23))))
    (if (i32.eq (local.get $c) (i32.const 46))    (then (local.set $nxt (i32.const 22)))) ;; '.'
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; ==========================================================================
  ;; DFA 2: SemVer 2.0 Matcher (states 24..35)
  ;; ^v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$
  ;; ==========================================================================
  (func $sv_s0 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $nxt (i32.const 0))
    (if (i32.eq (local.get $c) (i32.const 118)) (then (local.set $nxt (i32.const 25)))) ;; 'v'
    (if (i32.eq (local.get $c) (i32.const 48))  (then (local.set $nxt (i32.const 26)))) ;; '0'
    (if (i32.and (i32.ge_u (local.get $c) (i32.const 49)) (i32.le_u (local.get $c) (i32.const 57)))
      (then (local.set $nxt (i32.const 27))))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  (func $sv_s1 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $nxt (i32.const 0))
    (if (i32.eq (local.get $c) (i32.const 48)) (then (local.set $nxt (i32.const 26))))
    (if (i32.and (i32.ge_u (local.get $c) (i32.const 49)) (i32.le_u (local.get $c) (i32.const 57)))
      (then (local.set $nxt (i32.const 27))))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  (func $sv_s2 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 28) (i32.const 0) (i32.eq (local.get $c) (i32.const 46))))
  )

  (func $sv_s3 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 1)) (then (local.set $nxt (i32.const 27))))
    (if (i32.eq (local.get $c) (i32.const 46))   (then (local.set $nxt (i32.const 28))))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  (func $sv_s4 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $nxt (i32.const 0))
    (if (i32.eq (local.get $c) (i32.const 48)) (then (local.set $nxt (i32.const 29))))
    (if (i32.and (i32.ge_u (local.get $c) (i32.const 49)) (i32.le_u (local.get $c) (i32.const 57)))
      (then (local.set $nxt (i32.const 30))))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  (func $sv_s5 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 31) (i32.const 0) (i32.eq (local.get $c) (i32.const 46))))
  )

  (func $sv_s6 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 1)) (then (local.set $nxt (i32.const 30))))
    (if (i32.eq (local.get $c) (i32.const 46))   (then (local.set $nxt (i32.const 31))))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  (func $sv_s7 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end)) (then (return (i32.const 0))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $nxt (i32.const 0))
    (if (i32.eq (local.get $c) (i32.const 48)) (then (local.set $nxt (i32.const 32))))
    (if (i32.and (i32.ge_u (local.get $c) (i32.const 49)) (i32.le_u (local.get $c) (i32.const 57)))
      (then (local.set $nxt (i32.const 33))))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; ACCEPT state: patch == '0' (index 32)
  (func $sv_s8 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $nxt (i32.const 0))
    (if (i32.eq (local.get $c) (i32.const 45)) (then (local.set $nxt (i32.const 34)))) ;; '-'
    (if (i32.eq (local.get $c) (i32.const 43)) (then (local.set $nxt (i32.const 35)))) ;; '+'
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; ACCEPT state: patch digits (index 33)
  (func $sv_s9 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 1)) (then (local.set $nxt (i32.const 33))))
    (if (i32.eq (local.get $c) (i32.const 45))   (then (local.set $nxt (i32.const 34))))
    (if (i32.eq (local.get $c) (i32.const 43))   (then (local.set $nxt (i32.const 35))))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; ACCEPT state: SemVer prerelease [0-9A-Za-z.-]+ (index 34)
  (func $sv_s10 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (local $nxt i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (local.set $nxt (i32.const 0))
    (if (i32.and (local.get $cls) (i32.const 47)) (then (local.set $nxt (i32.const 34)))) ;; [0-9A-Za-z.-]
    (if (i32.eq (local.get $c) (i32.const 43))    (then (local.set $nxt (i32.const 35)))) ;; '+'
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (local.get $nxt))
  )

  ;; ACCEPT state: SemVer build metadata [0-9A-Za-z.-]+ (index 35)
  (func $sv_s11 (type $state_fn) (param $pos i32) (param $end i32) (param $hash i32) (result i32)
    (local $c i32)
    (local $cls i32)
    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return (i32.or (i32.shl (local.get $hash) (i32.const 1)) (i32.const 1)))))
    (local.set $c (i32.load8_u (local.get $pos)))
    (local.set $cls (i32.load8_u (local.get $c)))
    (return_call_indirect $dfa_states (type $state_fn)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $end)
      (i32.xor (i32.mul (local.get $hash) (i32.const 33)) (local.get $c))
      (select (i32.const 35) (i32.const 0) (i32.and (local.get $cls) (i32.const 47))))
  )

  ;; ==========================================================================
  ;; Typed Function-Reference Entrypoint Dispatcher (call_ref + br_on_null)
  ;; ==========================================================================
  (func $run_dfa (param $dfa_id i32) (param $start i32) (param $end i32) (result i32)
    (local $entry (ref null $state_fn))
    (local.set $entry (table.get $dfa_entry (local.get $dfa_id)))
    (block $null_entry
      (return_call_ref $state_fn
        (local.get $start)
        (local.get $end)
        (i32.const 5381)
        (ref.as_non_null (br_on_null $null_entry (local.get $entry)))
      )
    )
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; String Synthesis Helpers (writing candidate strings at memory[1024..])
  ;; ==========================================================================
  (func $append_cstr (param $dst i32) (param $src i32) (result i32)
    (local $c i32)
    (block $done
      (loop $lp
        (local.set $c (i32.load8_u (local.get $src)))
        (br_if $done (i32.eqz (local.get $c)))
        (i32.store8 (local.get $dst) (local.get $c))
        (local.set $dst (i32.add (local.get $dst) (i32.const 1)))
        (local.set $src (i32.add (local.get $src) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $dst)
  )

  (func $append_nth_cstr (param $dst i32) (param $base i32) (param $idx i32) (result i32)
    (local $k i32)
    (local.set $k (i32.const 0))
    (block $found
      (loop $skip
        (br_if $found (i32.ge_u (local.get $k) (local.get $idx)))
        (block $z
          (loop $scan
            (br_if $z (i32.eqz (i32.load8_u (local.get $base))))
            (local.set $base (i32.add (local.get $base) (i32.const 1)))
            (br $scan)
          )
        )
        (local.set $base (i32.add (local.get $base) (i32.const 1)))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $skip)
      )
    )
    (call $append_cstr (local.get $dst) (local.get $base))
  )

  (func $append_u32 (param $dst i32) (param $val i32) (result i32)
    (local $tmp i32)
    (local $len i32)
    (local $i i32)
    (if (i32.eqz (local.get $val))
      (then
        (i32.store8 (local.get $dst) (i32.const 48))
        (return (i32.add (local.get $dst) (i32.const 1)))
      )
    )
    ;; Write reversed digits at scratch memory[512..]
    (local.set $len (i32.const 0))
    (block $d_done
      (loop $d_lp
        (br_if $d_done (i32.eqz (local.get $val)))
        (i32.store8 (i32.add (i32.const 512) (local.get $len))
          (i32.add (i32.const 48) (i32.rem_u (local.get $val) (i32.const 10))))
        (local.set $val (i32.div_u (local.get $val) (i32.const 10)))
        (local.set $len (i32.add (local.get $len) (i32.const 1)))
        (br $d_lp)
      )
    )
    (local.set $i (local.get $len))
    (block $r_done
      (loop $r_lp
        (br_if $r_done (i32.eqz (local.get $i)))
        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (i32.store8 (local.get $dst) (i32.load8_u (i32.add (i32.const 512) (local.get $i))))
        (local.set $dst (i32.add (local.get $dst) (i32.const 1)))
        (br $r_lp)
      )
    )
    (local.get $dst)
  )

  ;; Build URL candidate into memory[1024..], returning end offset
  (func $build_url (param $s i32) (result i32)
    (local $p i32)
    (local.set $p (i32.const 1024))
    ;; scheme: 0="https", 1="http", 2="ftp" (invalid)
    (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.rem_u (local.get $s) (i32.const 3))))
    (i32.store8 (local.get $p) (i32.const 58)) ;; ':'
    (i32.store8 (i32.add (local.get $p) (i32.const 1)) (i32.const 47)) ;; '/'
    (i32.store8 (i32.add (local.get $p) (i32.const 2)) (i32.const 47)) ;; '/'
    (local.set $p (i32.add (local.get $p) (i32.const 3)))
    ;; subdomain (indices 3..8)
    (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 3) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 2)) (i32.const 6)))))
    (i32.store8 (local.get $p) (i32.const 46)) ;; '.'
    (local.set $p (i32.add (local.get $p) (i32.const 1)))
    ;; domain (indices 9..14)
    (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 9) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 5)) (i32.const 6)))))
    (i32.store8 (local.get $p) (i32.const 46)) ;; '.'
    (local.set $p (i32.add (local.get $p) (i32.const 1)))
    ;; tld (indices 15..20)
    (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 15) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 8)) (i32.const 6)))))
    ;; Optional port
    (if (i32.and (local.get $s) (i32.const 4))
      (then
        (i32.store8 (local.get $p) (i32.const 58)) ;; ':'
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (if (i32.ne (i32.and (local.get $s) (i32.const 31)) (i32.const 13))
          (then (local.set $p (call $append_u32 (local.get $p) (i32.add (i32.const 8000) (i32.and (local.get $s) (i32.const 511))))))
        )
      )
    )
    ;; Optional path (indices 21..24)
    (if (i32.and (local.get $s) (i32.const 8))
      (then
        (i32.store8 (local.get $p) (i32.const 47)) ;; '/'
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 21) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 11)) (i32.const 4)))))
      )
    )
    ;; Optional query (indices 25..27)
    (if (i32.and (local.get $s) (i32.const 16))
      (then
        (i32.store8 (local.get $p) (i32.const 63)) ;; '?'
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 25) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 13)) (i32.const 3)))))
      )
    )
    (local.get $p)
  )

  ;; Build Email candidate into memory[1024..], returning end offset
  (func $build_email (param $s i32) (result i32)
    (local $p i32)
    (local.set $p (i32.const 1024))
    ;; local part (indices 28..32; index 32 is "bad..user"!)
    (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 28) (i32.rem_u (local.get $s) (i32.const 5)))))
    (i32.store8 (local.get $p) (i32.const 64)) ;; '@'
    (local.set $p (i32.add (local.get $p) (i32.const 1)))
    ;; domain (indices 9..14)
    (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 9) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 3)) (i32.const 6)))))
    (if (i32.ne (i32.and (local.get $s) (i32.const 15)) (i32.const 7))
      (then
        (i32.store8 (local.get $p) (i32.const 46)) ;; '.'
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 15) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 7)) (i32.const 6)))))
      )
    )
    (local.get $p)
  )

  ;; Build SemVer candidate into memory[1024..], returning end offset
  (func $build_semver (param $s i32) (result i32)
    (local $p i32)
    (local.set $p (i32.const 1024))
    (if (i32.and (local.get $s) (i32.const 1))
      (then
        (i32.store8 (local.get $p) (i32.const 118)) ;; 'v'
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
      )
    )
    ;; Inject occasional leading zero error (01.2.3)
    (if (i32.eq (i32.and (local.get $s) (i32.const 15)) (i32.const 9))
      (then
        (i32.store8 (local.get $p) (i32.const 48)) ;; '0'
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
      )
    )
    (local.set $p (call $append_u32 (local.get $p) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 1)) (i32.const 15))))
    (i32.store8 (local.get $p) (i32.const 46))
    (local.set $p (i32.add (local.get $p) (i32.const 1)))
    (local.set $p (call $append_u32 (local.get $p) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 5)) (i32.const 32))))
    (i32.store8 (local.get $p) (i32.const 46))
    (local.set $p (i32.add (local.get $p) (i32.const 1)))
    (local.set $p (call $append_u32 (local.get $p) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 10)) (i32.const 64))))
    ;; Optional prerelease (indices 33..35)
    (if (i32.and (local.get $s) (i32.const 2))
      (then
        (i32.store8 (local.get $p) (i32.const 45)) ;; '-'
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 33) (i32.rem_u (i32.shr_u (local.get $s) (i32.const 14)) (i32.const 3)))))
      )
    )
    ;; Optional build metadata (indices 36..37)
    (if (i32.and (local.get $s) (i32.const 4))
      (then
        (i32.store8 (local.get $p) (i32.const 43)) ;; '+'
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (local.set $p (call $append_nth_cstr (local.get $p) (i32.const 4096) (i32.add (i32.const 36) (i32.and (i32.shr_u (local.get $s) (i32.const 16)) (i32.const 1)))))
      )
    )
    (local.get $p)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, returns u32 checksum)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $i i32)
    (local $rng i32)
    (local $end i32)
    (local $res i32)
    (local $acc i32)
    (local $matches i32)

    (call $init_char_classes)

    (local.set $acc (i32.const -2128831035)) ;; FNV-1a offset basis 0x811C9DC5
    (local.set $rng (i32.const 2463534242))
    (local.set $matches (i32.const 0))
    (local.set $i (i32.const 0))

    ;; Execute 9,000 candidate scans across URL, Email, and SemVer compiled DFAs
    ;; (~300,000+ direct tail-call state transitions via return_call_indirect)
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 9000)))

        ;; Xorshift32 PRNG
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

        ;; DFA 0: URL
        (local.set $end (call $build_url (local.get $rng)))
        (local.set $res (call $run_dfa (i32.const 0) (i32.const 1024) (local.get $end)))
        (if (local.get $res) (then (local.set $matches (i32.add (local.get $matches) (i32.const 1)))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $res)) (i32.const 16777619)))

        ;; DFA 1: Email
        (local.set $end (call $build_email (local.get $rng)))
        (local.set $res (call $run_dfa (i32.const 1) (i32.const 1024) (local.get $end)))
        (if (local.get $res) (then (local.set $matches (i32.add (local.get $matches) (i32.const 1)))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $res)) (i32.const 16777619)))

        ;; DFA 2: SemVer 2.0
        (local.set $end (call $build_semver (local.get $rng)))
        (local.set $res (call $run_dfa (i32.const 2) (i32.const 1024) (local.get $end)))
        (if (local.get $res) (then (local.set $matches (i32.add (local.get $matches) (i32.const 1)))))
        (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $res)) (i32.const 16777619)))

        ;; Also cross-test URL input against Email DFA (exercises fast rejection path)
        (if (i32.eqz (i32.and (local.get $i) (i32.const 7)))
          (then
            (local.set $end (call $build_url (local.get $rng)))
            (local.set $res (call $run_dfa (i32.const 1) (i32.const 1024) (local.get $end)))
            (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $res)) (i32.const 16777619)))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )

    (i32.mul (i32.xor (local.get $acc) (local.get $matches)) (i32.const 16777619))
  )
)
