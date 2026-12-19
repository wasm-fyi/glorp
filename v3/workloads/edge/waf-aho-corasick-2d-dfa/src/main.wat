(module
  ;; ==========================================================================
  ;; waf-aho-corasick-2d-dfa: Compressed-Alphabet Aho-Corasick 2000-Pattern WAF
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - branch-hinting : (@metadata.code.branch_hint "\00"/"\01") on hot 2D DFA
  ;;                      transition loop, cold match/alert paths, HTTP URL
  ;;                      percent-decoding fast path, and BFS queue loops
  ;;   - extended-const : Constant arithmetic (i32.add / i32.mul) for memory
  ;;                      slab layout globals & data segment offsets
  ;;   - tail-call      : return_call_indirect verdict dispatcher + return_call
  ;;                      request pipeline continuation (zero stack growth)
  ;;   - bulk-memory    : memory.fill (idempotent state/DFA reset) & memory.copy
  ;;                      (2,048 OWASP signature expansion & HTTP assembly)
  ;; ==========================================================================

  (type $verdict_fn (func (param i32 i32 i32 i32 i64) (result i64)))

  ;; 80 pages = 5,242,880 bytes (5 MiB)
  (memory (export "memory") 80)

  ;; --------------------------------------------------------------------------
  ;; Memory Layout Constants (Wasm 3.0 extended-const arithmetic expressions)
  ;; --------------------------------------------------------------------------
  (global $CORE_SIGS_BASE  i32 (i32.const 0x000000))
  (global $PREFIXES_BASE   i32 (i32.add (i32.const 0x000000) (i32.const 0x001000)))
  (global $BENIGN_BASE     i32 (i32.add (i32.const 0x001000) (i32.const 0x000800)))
  (global $EQ_CLASS_MAP    i32 (i32.mul (i32.const 32) (i32.const 256)))        ;; 0x002000 (256 B)
  (global $BYTE_SEEN       i32 (i32.add (i32.const 0x002000) (i32.const 256)))  ;; 0x002100 (256 B)
  (global $STATS_BASE      i32 (i32.add (i32.const 0x002000) (i32.const 512)))  ;; 0x002200 (256 B)

  ;; Expanded 2,048 OWASP patterns
  (global $PAT_DESC_BASE   i32 (i32.mul (i32.const 64) (i32.const 256)))        ;; 0x004000 (2048 * 8 = 16 KiB)
  (global $PAT_BYTES_BASE  i32 (i32.add (i32.const 0x004000) (i32.mul (i32.const 2048) (i32.const 8)))) ;; 0x008000 (96 KiB)

  ;; Aho-Corasick state arrays (MAX_STATES = 32768)
  (global $MAX_STATES      i32 (i32.mul (i32.const 32) (i32.const 1024)))       ;; 32768
  (global $FAIL_BASE       i32 (i32.mul (i32.const 128) (i32.const 1024)))      ;; 0x020000 (128 KiB, i32)
  (global $OUT_CNT_BASE    i32 (i32.add (i32.const 0x020000) (i32.mul (i32.const 32768) (i32.const 4)))) ;; 0x040000 (64 KiB, u16)
  (global $OUT_SCORE_BASE  i32 (i32.add (i32.const 0x040000) (i32.mul (i32.const 32768) (i32.const 2)))) ;; 0x050000 (64 KiB, u16)
  (global $OUT_CAT_BASE    i32 (i32.add (i32.const 0x050000) (i32.mul (i32.const 32768) (i32.const 2)))) ;; 0x060000 (32 KiB, u8)
  (global $BFS_Q_BASE      i32 (i32.add (i32.const 0x060000) (i32.const 0x010000))) ;; 0x070000 (128 KiB, i32)

  ;; HTTP Request raw & normalized scratch buffers
  (global $RAW_BUF_BASE    i32 (i32.add (i32.const 0x070000) (i32.mul (i32.const 32768) (i32.const 4)))) ;; 0x090000 (16 KiB)
  (global $NORM_BUF_BASE   i32 (i32.add (i32.const 0x090000) (i32.const 0x004000))) ;; 0x094000 (16 KiB)

  ;; Compressed-Alphabet 2D DFA Transition Matrix:
  ;; 32768 states x 64 equivalence classes x 2 bytes (u16) = 4,194,304 bytes (4 MiB)
  (global $DFA_BASE        i32 (i32.add (i32.const 0x090000) (i32.mul (i32.const 2) (i32.const 0x008000)))) ;; 0x0A0000
  (global $DFA_BYTES       i32 (i32.mul (i32.const 32768) (i32.mul (i32.const 64) (i32.const 2))))          ;; 0x400000

  ;; Workload scale constants
  (global $NUM_CORE_SIGS   i32 (i32.const 64))
  (global $NUM_PREFIXES    i32 (i32.const 32))
  (global $NUM_PATTERNS    i32 (i32.mul (i32.const 64) (i32.const 32)))         ;; 2048 OWASP patterns
  (global $NUM_REQUESTS    i32 (i32.const 2048))

  ;; Mutable runtime state (all reset at start of benchmark())
  (global $num_classes     (mut i32) (i32.const 1))
  (global $num_states      (mut i32) (i32.const 1))
  (global $rng_state       (mut i64) (i64.const 0))

  ;; --------------------------------------------------------------------------
  ;; Typed Verdict Dispatch Table (Wasm 3.0 typed funcref table + tail-call)
  ;; --------------------------------------------------------------------------
  (table $verdict_tbl 4 (ref $verdict_fn) (ref.func $verdict_allow))
  (elem (i32.const 0) (ref $verdict_fn)
    (ref.func $verdict_allow)
    (ref.func $verdict_log_notice)
    (ref.func $verdict_challenge)
    (ref.func $verdict_block_critical)
  )

  ;; --------------------------------------------------------------------------
  ;; Embedded OWASP CRS Core Signatures at 0x000000 (64 entries)
  ;; Record format: [cat: u8 (1..6)][sev: u8 (2..5)][lowercase ascii...][\00]
  ;;   cat 1 = SQLi, cat 2 = XSS, cat 3 = LFI/Traversal,
  ;;   cat 4 = CMDi/RCE, cat 5 = SSRF/Log4Shell/SSTI, cat 6 = HTTP Smuggling
  ;; --------------------------------------------------------------------------
  (data (i32.const 0x000000)
    ;; --- Category 1: SQL Injection (16 signatures) ---
    "\01\05union select\00"
    "\01\05select from \00"
    "\01\05drop table\00"
    "\01\04insert into \00"
    "\01\05waitfor delay\00"
    "\01\05benchmark(\00"
    "\01\05pg_sleep(\00"
    "\01\05information_schema\00"
    "\01\05load_file(\00"
    "\01\05into outfile\00"
    "\01\05xp_cmdshell\00"
    "\01\04extractvalue(\00"
    "\01\04updatexml(\00"
    "\01\03having 1=1\00"
    "\01\04' or '1'='1\00"
    "\01\04or 1=1--\00"
    ;; --- Category 2: Cross-Site Scripting / XSS (14 signatures) ---
    "\02\05<script>\00"
    "\02\05</script>\00"
    "\02\05javascript:\00"
    "\02\04onerror=\00"
    "\02\04onload=\00"
    "\02\03onfocus=\00"
    "\02\03onmouseover=\00"
    "\02\05document.cookie\00"
    "\02\04document.domain\00"
    "\02\04window.location\00"
    "\02\04fromcharcode(\00"
    "\02\04<iframe \00"
    "\02\05<svg/onload\00"
    "\02\05data:text/html\00"
    ;; --- Category 3: Path Traversal & LFI (12 signatures) ---
    "\03\05../etc/passwd\00"
    "\03\05../etc/shadow\00"
    "\03\05/proc/self/environ\00"
    "\03\04..\\windows\\win.ini\00"
    "\03\04/boot.ini\00"
    "\03\04web.config\00"
    "\03\04.htaccess\00"
    "\03\05.git/config\00"
    "\03\05php://filter\00"
    "\03\05phar://\00"
    "\03\05expect://\00"
    "\03\04file:///etc/\00"
    ;; --- Category 4: OS Command Injection & RCE (10 signatures) ---
    "\04\05;cat /etc/\00"
    "\04\05|whoami\00"
    "\04\04$(id)\00"
    "\04\05/bin/sh -c\00"
    "\04\05/bin/bash -i\00"
    "\04\05cmd.exe /c\00"
    "\04\05powershell -enc\00"
    "\04\04wget http://\00"
    "\04\04curl -s http://\00"
    "\04\05nc -e /bin/sh\00"
    ;; --- Category 5: SSRF / Log4Shell / SSTI (8 signatures) ---
    "\05\05169.254.169.254\00"
    "\05\05metadata.google.internal\00"
    "\05\05${jndi:ldap://\00"
    "\05\05${jndi:rmi://\00"
    "\05\05${jndi:dns://\00"
    "\05\04{{7*7}}\00"
    "\05\04gopher://127.0.0.1\00"
    "\05\04dict://127.0.0.1\00"
    ;; --- Category 6: Protocol / Header Smuggling (4 signatures) ---
    "\06\04transfer-encoding: chunked\00"
    "\06\03x-forwarded-host: \00"
    "\06\03x-original-url: /\00"
    "\06\04set-cookie: admin=1\00"
    "\00\00"
  )

  ;; --------------------------------------------------------------------------
  ;; Embedded 32 OWASP Context/Evasion Prefixes at 0x001000 (extended-const offset)
  ;; 64 core signatures x 32 prefixes = 2,048 distinct OWASP WAF signatures!
  ;; --------------------------------------------------------------------------
  (data (i32.add (i32.const 0x000000) (i32.const 0x001000))
    "\00"               ;; 0: direct match (empty prefix)
    "?\00"              ;; 1
    "&id=\00"           ;; 2
    "&q=\00"            ;; 3
    "/\00"              ;; 4
    " \00"              ;; 5
    "/**/\00"           ;; 6
    "(\00"              ;; 7
    "\"\00"             ;; 8
    "=\00"              ;; 9
    "; \00"             ;; 10
    "| \00"             ;; 11
    "--\00"             ;; 12
    "/*\00"             ;; 13
    "://\00"            ;; 14
    "user=\00"          ;; 15
    "path=\00"          ;; 16
    "cmd=\00"           ;; 17
    "url=\00"           ;; 18
    "src=\00"           ;; 19
    "href=\00"          ;; 20
    "file=\00"          ;; 21
    "page=\00"          ;; 22
    "next=\00"          ;; 23
    "search=\00"        ;; 24
    "filter=\00"        ;; 25
    "sort=\00"          ;; 26
    "token=\00"         ;; 27
    "host=\00"          ;; 28
    "body=\00"          ;; 29
    "data=\00"          ;; 30
    "x-api=\00"         ;; 31
    "\00"
  )

  ;; --------------------------------------------------------------------------
  ;; Benign HTTP/1.1 Request Segments at 0x001800 (for realistic traffic synthesis)
  ;; --------------------------------------------------------------------------
  (data (i32.add (i32.const 0x001000) (i32.const 0x000800))
    "GET /api/v2/catalog/items?category=electronics&limit=25&offset=50 HTTP/1.1\r\nHost: edge.shop.example\r\nUser-Agent: Mozilla/5.0\r\nAccept: application/json\r\n\r\n\00"
    "POST /api/v2/checkout/cart HTTP/1.1\r\nHost: api.commerce.example\r\nContent-Type: application/json\r\n\r\n{\"sku\":\"prod-8821\",\"qty\":2,\"currency\":\"USD\",\"coupon\":\"SAVE10\"}\00"
    "GET /static/assets/bundle.v42.js?v=20261218 HTTP/1.1\r\nHost: cdn.media.example\r\nAccept-Encoding: br, gzip\r\nCache-Control: max-age=3600\r\n\r\n\00"
    "PUT /api/v1/profile/settings HTTP/1.1\r\nHost: app.saas.example\r\nAuthorization: Bearer tok_9f82a7c1\r\n\r\n{\"theme\":\"dark\",\"locale\":\"en-US\",\"tz\":\"America/Los_Angeles\"}\00"
    "POST /graphql HTTP/1.1\r\nHost: graph.cloud.example\r\nContent-Type: application/json\r\n\r\n{\"operationName\":\"ListProjects\",\"variables\":{\"org\":\"acme\",\"page\":3}}\00"
    "GET /healthz/ready?region=us-west-2&zone=az1 HTTP/1.1\r\nHost: mesh.internal.example\r\nX-Request-Id: req-7a8b9c0d\r\n\r\n\00"
    "DELETE /api/v2/sessions/sess_44129?reason=logout HTTP/1.1\r\nHost: auth.identity.example\r\nOrigin: https://app.example\r\n\r\n\00"
    "POST /v1/telemetry/events HTTP/1.1\r\nHost: ingest.metrics.example\r\nContent-Type: application/json\r\n\r\n{\"service\":\"gateway\",\"p99_ms\":14.2,\"status\":200}\00"
    "\00"
  )

  ;; --------------------------------------------------------------------------
  ;; Utility Helpers: PRNG, FNV-1a mix, Hex nibble decoder
  ;; --------------------------------------------------------------------------
  (func $rng_next (result i64)
    (local $x i64)
    (local.set $x (global.get $rng_state))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 12))))
    (local.set $x (i64.xor (local.get $x) (i64.shl (local.get $x) (i64.const 25))))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))))
    (global.set $rng_state (local.get $x))
    (i64.mul (local.get $x) (i64.const 2685821657736338717))
  )

  (func $rng_u32 (param $bound i32) (result i32)
    (i32.rem_u (i32.wrap_i64 (call $rng_next)) (local.get $bound))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  (func $hex_val (param $c i32) (result i32)
    (if (i32.and (i32.ge_u (local.get $c) (i32.const 48)) (i32.le_u (local.get $c) (i32.const 57)))
      (then (return (i32.sub (local.get $c) (i32.const 48)))))
    (if (i32.and (i32.ge_u (local.get $c) (i32.const 65)) (i32.le_u (local.get $c) (i32.const 70)))
      (then (return (i32.sub (local.get $c) (i32.const 55)))))
    (if (i32.and (i32.ge_u (local.get $c) (i32.const 97)) (i32.le_u (local.get $c) (i32.const 102)))
      (then (return (i32.sub (local.get $c) (i32.const 87)))))
    (i32.const -1)
  )

  ;; Measure null-terminated C-string length at $ptr
  (func $cstrlen (param $ptr i32) (result i32)
    (local $p i32)
    (local.set $p (local.get $ptr))
    (block $done
      (loop $lp
        (i32.eqz (i32.load8_u (local.get $p)))
        (@metadata.code.branch_hint "\00")
        (br_if $done)
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.sub (local.get $p) (local.get $ptr))
  )

  ;; Locate N-th null-terminated record in a packed table starting at $base
  ;; ($hdr_bytes is 2 for core sigs [cat, sev], 0 for plain strings)
  (func $find_nth_record (param $base i32) (param $idx i32) (param $hdr_bytes i32) (result i32)
    (local $p i32)
    (local $i i32)
    (local.set $p (local.get $base))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $idx)))
        (local.set $p (i32.add (local.get $p) (local.get $hdr_bytes)))
        (local.set $p (i32.add (local.get $p) (i32.add (call $cstrlen (local.get $p)) (i32.const 1))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $p)
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 1: Expand 64 Core OWASP Signatures x 32 Context Prefixes = 2,048 Rules
  ;;          and compute exact Alphabet Equivalence-Class Compression Map
  ;; --------------------------------------------------------------------------
  (func $expand_patterns_and_compress_alphabet (result i32)
    (local $pref_idx i32)
    (local $core_idx i32)
    (local $pref_ptr i32)
    (local $pref_len i32)
    (local $core_ptr i32)
    (local $core_len i32)
    (local $cat i32)
    (local $sev i32)
    (local $pat_id i32)
    (local $write_ptr i32)
    (local $desc_ptr i32)
    (local $total_len i32)
    (local $j i32)
    (local $b i32)
    (local $cls i32)

    ;; Zero byte_seen and eq_class_map via bulk-memory
    (memory.fill (global.get $EQ_CLASS_MAP) (i32.const 0) (i32.const 512))

    (local.set $pat_id (i32.const 0))
    (local.set $write_ptr (global.get $PAT_BYTES_BASE))
    (local.set $pref_ptr (global.get $PREFIXES_BASE))
    (local.set $pref_idx (i32.const 0))

    (block $pref_done
      (loop $pref_lp
        (br_if $pref_done (i32.ge_u (local.get $pref_idx) (global.get $NUM_PREFIXES)))
        (local.set $pref_len (call $cstrlen (local.get $pref_ptr)))

        (local.set $core_ptr (global.get $CORE_SIGS_BASE))
        (local.set $core_idx (i32.const 0))
        (block $core_done
          (loop $core_lp
            (br_if $core_done (i32.ge_u (local.get $core_idx) (global.get $NUM_CORE_SIGS)))
            (local.set $cat (i32.load8_u (local.get $core_ptr)))
            (local.set $sev (i32.load8_u (i32.add (local.get $core_ptr) (i32.const 1))))
            (local.set $core_len (call $cstrlen (i32.add (local.get $core_ptr) (i32.const 2))))

            ;; Copy prefix + core into pattern bytes pool using bulk-memory memory.copy
            (if (i32.gt_u (local.get $pref_len) (i32.const 0))
              (then
                (memory.copy (local.get $write_ptr) (local.get $pref_ptr) (local.get $pref_len))
              )
            )
            (memory.copy
              (i32.add (local.get $write_ptr) (local.get $pref_len))
              (i32.add (local.get $core_ptr) (i32.const 2))
              (local.get $core_len)
            )
            (local.set $total_len (i32.add (local.get $pref_len) (local.get $core_len)))

            ;; Mark seen bytes for equivalence-class alphabet compression
            (local.set $j (i32.const 0))
            (block $mark_done
              (loop $mark_lp
                (br_if $mark_done (i32.ge_u (local.get $j) (local.get $total_len)))
                (local.set $b (i32.load8_u (i32.add (local.get $write_ptr) (local.get $j))))
                (i32.store8 (i32.add (global.get $BYTE_SEEN) (local.get $b)) (i32.const 1))
                (local.set $j (i32.add (local.get $j) (i32.const 1)))
                (@metadata.code.branch_hint "\01")
                (br $mark_lp)
              )
            )

            ;; Store pattern descriptor: [offset: u32][len: u16][cat: u8][sev: u8]
            (local.set $desc_ptr (i32.add (global.get $PAT_DESC_BASE) (i32.shl (local.get $pat_id) (i32.const 3))))
            (i32.store (local.get $desc_ptr) (local.get $write_ptr))
            (i32.store16 (i32.add (local.get $desc_ptr) (i32.const 4)) (local.get $total_len))
            (i32.store8 (i32.add (local.get $desc_ptr) (i32.const 6)) (local.get $cat))
            (i32.store8 (i32.add (local.get $desc_ptr) (i32.const 7)) (local.get $sev))

            (local.set $write_ptr (i32.add (local.get $write_ptr) (local.get $total_len)))
            (local.set $pat_id (i32.add (local.get $pat_id) (i32.const 1)))
            (local.set $core_ptr (i32.add (local.get $core_ptr) (i32.add (local.get $core_len) (i32.const 3))))
            (local.set $core_idx (i32.add (local.get $core_idx) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $core_lp)
          )
        )

        (local.set $pref_ptr (i32.add (local.get $pref_ptr) (i32.add (local.get $pref_len) (i32.const 1))))
        (local.set $pref_idx (i32.add (local.get $pref_idx) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $pref_lp)
      )
    )

    ;; Assign equivalence classes: class 0 = all non-occurring bytes; 1..K-1 = active bytes
    (local.set $cls (i32.const 1))
    (local.set $b (i32.const 0))
    (block $eq_done
      (loop $eq_lp
        (br_if $eq_done (i32.ge_u (local.get $b) (i32.const 256)))
        (if (i32.load8_u (i32.add (global.get $BYTE_SEEN) (local.get $b)))
          (then
            ;; Clamp safety: must fit within 64-column DFA stride
            (i32.ge_u (local.get $cls) (i32.const 64))
            (@metadata.code.branch_hint "\00")
            (if (then (unreachable)))
            (i32.store8 (i32.add (global.get $EQ_CLASS_MAP) (local.get $b)) (local.get $cls))
            (local.set $cls (i32.add (local.get $cls) (i32.const 1)))
          )
        )
        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (br $eq_lp)
      )
    )

    (global.set $num_classes (local.get $cls))
    (local.get $pat_id)
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 2: Build Trie + Aho-Corasick Failure Links + Complete 2D DFA Matrix
  ;; --------------------------------------------------------------------------
  (func $build_aho_corasick_2d_dfa (result i32)
    (local $pat_id i32)
    (local $desc_ptr i32)
    (local $p_off i32)
    (local $p_len i32)
    (local $cat i32)
    (local $sev i32)
    (local $state i32)
    (local $next_st i32)
    (local $j i32)
    (local $eq i32)
    (local $cell_addr i32)
    (local $nstates i32)
    (local $nclasses i32)
    ;; BFS locals
    (local $q_head i32)
    (local $q_tail i32)
    (local $u i32)
    (local $v i32)
    (local $f i32)
    (local $c i32)
    (local $u_row i32)
    (local $f_row i32)

    ;; Bulk-zero metadata & 2D DFA matrix for 100% idempotent fresh build
    (memory.fill (global.get $FAIL_BASE) (i32.const 0) (i32.mul (global.get $MAX_STATES) (i32.const 4)))
    (memory.fill (global.get $OUT_CNT_BASE) (i32.const 0) (i32.mul (global.get $MAX_STATES) (i32.const 2)))
    (memory.fill (global.get $OUT_SCORE_BASE) (i32.const 0) (i32.mul (global.get $MAX_STATES) (i32.const 2)))
    (memory.fill (global.get $OUT_CAT_BASE) (i32.const 0) (global.get $MAX_STATES))
    (memory.fill (global.get $DFA_BASE) (i32.const 0) (global.get $DFA_BYTES))

    (local.set $nstates (i32.const 1))
    (local.set $nclasses (global.get $num_classes))

    ;; Step 2a: Insert all 2,048 OWASP patterns into compressed-alphabet Trie
    (local.set $pat_id (i32.const 0))
    (block $ins_done
      (loop $ins_lp
        (br_if $ins_done (i32.ge_u (local.get $pat_id) (global.get $NUM_PATTERNS)))
        (local.set $desc_ptr (i32.add (global.get $PAT_DESC_BASE) (i32.shl (local.get $pat_id) (i32.const 3))))
        (local.set $p_off (i32.load (local.get $desc_ptr)))
        (local.set $p_len (i32.load16_u (i32.add (local.get $desc_ptr) (i32.const 4))))
        (local.set $cat (i32.load8_u (i32.add (local.get $desc_ptr) (i32.const 6))))
        (local.set $sev (i32.load8_u (i32.add (local.get $desc_ptr) (i32.const 7))))

        (local.set $state (i32.const 0))
        (local.set $j (i32.const 0))
        (block $char_done
          (loop $char_lp
            (br_if $char_done (i32.ge_u (local.get $j) (local.get $p_len)))
            (local.set $eq
              (i32.load8_u
                (i32.add
                  (global.get $EQ_CLASS_MAP)
                  (i32.load8_u (i32.add (local.get $p_off) (local.get $j))))))
            ;; DFA cell address = DFA_BASE + ((state << 6) | eq) << 1
            (local.set $cell_addr
              (i32.add
                (global.get $DFA_BASE)
                (i32.shl (i32.or (i32.shl (local.get $state) (i32.const 6)) (local.get $eq)) (i32.const 1))))
            (local.set $next_st (i32.load16_u (local.get $cell_addr)))
            (if (i32.eqz (local.get $next_st))
              (then
                (local.set $next_st (local.get $nstates))
                (local.set $nstates (i32.add (local.get $nstates) (i32.const 1)))
                (i32.ge_u (local.get $nstates) (global.get $MAX_STATES))
                (@metadata.code.branch_hint "\00")
                (if (then (unreachable)))
                (i32.store16 (local.get $cell_addr) (local.get $next_st))
              )
            )
            (local.set $state (local.get $next_st))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $char_lp)
          )
        )

        ;; Attach output rule count, severity score, and OWASP category bitmask
        (i32.store16
          (i32.add (global.get $OUT_CNT_BASE) (i32.shl (local.get $state) (i32.const 1)))
          (i32.add
            (i32.load16_u (i32.add (global.get $OUT_CNT_BASE) (i32.shl (local.get $state) (i32.const 1))))
            (i32.const 1)))
        (i32.store16
          (i32.add (global.get $OUT_SCORE_BASE) (i32.shl (local.get $state) (i32.const 1)))
          (i32.add
            (i32.load16_u (i32.add (global.get $OUT_SCORE_BASE) (i32.shl (local.get $state) (i32.const 1))))
            (local.get $sev)))
        (i32.store8
          (i32.add (global.get $OUT_CAT_BASE) (local.get $state))
          (i32.or
            (i32.load8_u (i32.add (global.get $OUT_CAT_BASE) (local.get $state)))
            (i32.shl (i32.const 1) (i32.sub (local.get $cat) (i32.const 1)))))

        (local.set $pat_id (i32.add (local.get $pat_id) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $ins_lp)
      )
    )

    (global.set $num_states (local.get $nstates))

    ;; Step 2b: BFS Failure-Link Construction & Complete 2D DFA Table Materialization
    (local.set $q_head (i32.const 0))
    (local.set $q_tail (i32.const 0))

    ;; Enqueue depth-1 states from root (state 0); root missing transitions already stay at 0
    (local.set $c (i32.const 0))
    (block $root_done
      (loop $root_lp
        (br_if $root_done (i32.ge_u (local.get $c) (local.get $nclasses)))
        (local.set $v (i32.load16_u (i32.add (global.get $DFA_BASE) (i32.shl (local.get $c) (i32.const 1)))))
        (if (i32.ne (local.get $v) (i32.const 0))
          (then
            (i32.store (i32.add (global.get $FAIL_BASE) (i32.shl (local.get $v) (i32.const 2))) (i32.const 0))
            (i32.store (i32.add (global.get $BFS_Q_BASE) (i32.shl (local.get $q_tail) (i32.const 2))) (local.get $v))
            (local.set $q_tail (i32.add (local.get $q_tail) (i32.const 1)))
          )
        )
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $root_lp)
      )
    )

    ;; Main BFS loop: fill every state's full 2D DFA row + merge suffix match outputs
    (block $bfs_done
      (loop $bfs_lp
        (i32.ge_u (local.get $q_head) (local.get $q_tail))
        (@metadata.code.branch_hint "\00")
        (br_if $bfs_done)

        (local.set $u (i32.load (i32.add (global.get $BFS_Q_BASE) (i32.shl (local.get $q_head) (i32.const 2)))))
        (local.set $q_head (i32.add (local.get $q_head) (i32.const 1)))
        (local.set $f (i32.load (i32.add (global.get $FAIL_BASE) (i32.shl (local.get $u) (i32.const 2)))))

        ;; Propagate failure-link dictionary suffix outputs to state u
        (if (i32.ne (i32.load16_u (i32.add (global.get $OUT_CNT_BASE) (i32.shl (local.get $f) (i32.const 1)))) (i32.const 0))
          (then
            (i32.store16
              (i32.add (global.get $OUT_CNT_BASE) (i32.shl (local.get $u) (i32.const 1)))
              (i32.add
                (i32.load16_u (i32.add (global.get $OUT_CNT_BASE) (i32.shl (local.get $u) (i32.const 1))))
                (i32.load16_u (i32.add (global.get $OUT_CNT_BASE) (i32.shl (local.get $f) (i32.const 1))))))
            (i32.store16
              (i32.add (global.get $OUT_SCORE_BASE) (i32.shl (local.get $u) (i32.const 1)))
              (i32.add
                (i32.load16_u (i32.add (global.get $OUT_SCORE_BASE) (i32.shl (local.get $u) (i32.const 1))))
                (i32.load16_u (i32.add (global.get $OUT_SCORE_BASE) (i32.shl (local.get $f) (i32.const 1))))))
            (i32.store8
              (i32.add (global.get $OUT_CAT_BASE) (local.get $u))
              (i32.or
                (i32.load8_u (i32.add (global.get $OUT_CAT_BASE) (local.get $u)))
                (i32.load8_u (i32.add (global.get $OUT_CAT_BASE) (local.get $f)))))
          )
        )

        ;; Complete DFA row for state u across all compressed equivalence classes 0..nclasses-1
        (local.set $u_row (i32.add (global.get $DFA_BASE) (i32.shl (local.get $u) (i32.const 7))))
        (local.set $f_row (i32.add (global.get $DFA_BASE) (i32.shl (local.get $f) (i32.const 7))))
        (local.set $c (i32.const 0))
        (block $col_done
          (loop $col_lp
            (i32.ge_u (local.get $c) (local.get $nclasses))
            (@metadata.code.branch_hint "\00")
            (br_if $col_done)

            (local.set $cell_addr (i32.add (local.get $u_row) (i32.shl (local.get $c) (i32.const 1))))
            (local.set $v (i32.load16_u (local.get $cell_addr)))
            (i32.ne (local.get $v) (i32.const 0))
            (@metadata.code.branch_hint "\00")
            (if
              (then
                ;; Real trie edge: set fail[v] = dfa[fail[u]][c] and enqueue v
                (i32.store
                  (i32.add (global.get $FAIL_BASE) (i32.shl (local.get $v) (i32.const 2)))
                  (i32.load16_u (i32.add (local.get $f_row) (i32.shl (local.get $c) (i32.const 1)))))
                (i32.store
                  (i32.add (global.get $BFS_Q_BASE) (i32.shl (local.get $q_tail) (i32.const 2)))
                  (local.get $v))
                (local.set $q_tail (i32.add (local.get $q_tail) (i32.const 1)))
              )
              (else
                ;; Missing trie edge: copy direct DFA failure transition dfa[u][c] = dfa[fail[u]][c]
                (i32.store16
                  (local.get $cell_addr)
                  (i32.load16_u (i32.add (local.get $f_row) (i32.shl (local.get $c) (i32.const 1)))))
              )
            )
            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $col_lp)
          )
        )

        (@metadata.code.branch_hint "\01")
        (br $bfs_lp)
      )
    )

    (local.get $nstates)
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 3: Synthetic HTTP/1.1 Payload Generator (82% Benign, 18% OWASP Attacks)
  ;;          Returns raw payload byte length in RAW_BUF_BASE
  ;; --------------------------------------------------------------------------
  (func $synth_http_request (param $req_idx i32) (result i32)
    (local $tpl_idx i32)
    (local $tpl_ptr i32)
    (local $tpl_len i32)
    (local $out_len i32)
    (local $pat_id i32)
    (local $desc_ptr i32)
    (local $p_off i32)
    (local $p_len i32)
    (local $dst i32)
    (local $k i32)
    (local $ch i32)
    (local $hi i32)
    (local $lo i32)
    (local $roll i32)

    ;; Copy 2 concatenated benign HTTP templates (realistic ~300-byte request)
    (local.set $tpl_idx (call $rng_u32 (i32.const 8)))
    (local.set $tpl_ptr (call $find_nth_record (global.get $BENIGN_BASE) (local.get $tpl_idx) (i32.const 0)))
    (local.set $tpl_len (call $cstrlen (local.get $tpl_ptr)))
    (memory.copy (global.get $RAW_BUF_BASE) (local.get $tpl_ptr) (local.get $tpl_len))
    (local.set $out_len (local.get $tpl_len))

    (local.set $tpl_idx (call $rng_u32 (i32.const 8)))
    (local.set $tpl_ptr (call $find_nth_record (global.get $BENIGN_BASE) (local.get $tpl_idx) (i32.const 0)))
    (local.set $tpl_len (call $cstrlen (local.get $tpl_ptr)))
    (memory.copy (i32.add (global.get $RAW_BUF_BASE) (local.get $out_len)) (local.get $tpl_ptr) (local.get $tpl_len))
    (local.set $out_len (i32.add (local.get $out_len) (local.get $tpl_len)))

    ;; Inject OWASP attack payload (some URL-encoded & mixed-case) in ~18% of requests
    (local.set $roll (call $rng_u32 (i32.const 100)))
    (i32.lt_u (local.get $roll) (i32.const 18))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (local.set $pat_id (call $rng_u32 (global.get $NUM_PATTERNS)))
        (local.set $desc_ptr (i32.add (global.get $PAT_DESC_BASE) (i32.shl (local.get $pat_id) (i32.const 3))))
        (local.set $p_off (i32.load (local.get $desc_ptr)))
        (local.set $p_len (i32.load16_u (i32.add (local.get $desc_ptr) (i32.const 4))))
        (local.set $dst (i32.add (global.get $RAW_BUF_BASE) (local.get $out_len)))

        ;; Write attack bytes with evasion transforms (uppercase & %HH encoding on every 5th byte)
        (local.set $k (i32.const 0))
        (block $inj_done
          (loop $inj_lp
            (br_if $inj_done (i32.ge_u (local.get $k) (local.get $p_len)))
            (local.set $ch (i32.load8_u (i32.add (local.get $p_off) (local.get $k))))
            (if (i32.and (i32.eq (i32.rem_u (local.get $k) (i32.const 5)) (i32.const 2)) (i32.lt_u (local.get $roll) (i32.const 10)))
              (then
                ;; Percent-encode this byte as %HH
                (i32.store8 (local.get $dst) (i32.const 37)) ;; '%'
                (local.set $hi (i32.shr_u (local.get $ch) (i32.const 4)))
                (local.set $lo (i32.and (local.get $ch) (i32.const 15)))
                (i32.store8
                  (i32.add (local.get $dst) (i32.const 1))
                  (select (i32.add (local.get $hi) (i32.const 48)) (i32.add (local.get $hi) (i32.const 55)) (i32.lt_u (local.get $hi) (i32.const 10))))
                (i32.store8
                  (i32.add (local.get $dst) (i32.const 2))
                  (select (i32.add (local.get $lo) (i32.const 48)) (i32.add (local.get $lo) (i32.const 55)) (i32.lt_u (local.get $lo) (i32.const 10))))
                (local.set $dst (i32.add (local.get $dst) (i32.const 3)))
              )
              (else
                ;; Uppercase alternating letters to test case-folding normalization
                (if (i32.and (i32.and (i32.ge_u (local.get $ch) (i32.const 97)) (i32.le_u (local.get $ch) (i32.const 122))) (i32.and (local.get $k) (i32.const 1)))
                  (then (local.set $ch (i32.sub (local.get $ch) (i32.const 32))))
                )
                (i32.store8 (local.get $dst) (local.get $ch))
                (local.set $dst (i32.add (local.get $dst) (i32.const 1)))
              )
            )
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $inj_lp)
          )
        )
        (local.set $out_len (i32.sub (local.get $dst) (global.get $RAW_BUF_BASE)))

        ;; Occasionally inject a second chained payload (multi-vector attack -> CRITICAL BLOCK)
        (i32.lt_u (local.get $roll) (i32.const 6))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $pat_id (call $rng_u32 (global.get $NUM_PATTERNS)))
            (local.set $desc_ptr (i32.add (global.get $PAT_DESC_BASE) (i32.shl (local.get $pat_id) (i32.const 3))))
            (local.set $p_off (i32.load (local.get $desc_ptr)))
            (local.set $p_len (i32.load16_u (i32.add (local.get $desc_ptr) (i32.const 4))))
            (memory.copy (i32.add (global.get $RAW_BUF_BASE) (local.get $out_len)) (local.get $p_off) (local.get $p_len))
            (local.set $out_len (i32.add (local.get $out_len) (local.get $p_len)))
          )
        )
      )
    )

    (local.get $out_len)
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 4: HTTP Request Normalizer (URL %HH Decode + Lowercase Folding)
  ;;          Branch-hinted for ASCII fast path
  ;; --------------------------------------------------------------------------
  (func $normalize_http_payload (param $raw_len i32) (result i32)
    (local $src i32)
    (local $end i32)
    (local $dst i32)
    (local $b i32)
    (local $h1 i32)
    (local $h2 i32)

    (local.set $src (global.get $RAW_BUF_BASE))
    (local.set $end (i32.add (local.get $src) (local.get $raw_len)))
    (local.set $dst (global.get $NORM_BUF_BASE))

    (block $done
      (loop $lp
        (i32.ge_u (local.get $src) (local.get $end))
        (@metadata.code.branch_hint "\00")
        (br_if $done)

        (local.set $b (i32.load8_u (local.get $src)))

        ;; Cold path: percent-encoded '%HH' sequence
        (i32.and
          (i32.eq (local.get $b) (i32.const 37))
          (i32.le_u (i32.add (local.get $src) (i32.const 3)) (local.get $end)))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $h1 (call $hex_val (i32.load8_u (i32.add (local.get $src) (i32.const 1)))))
            (local.set $h2 (call $hex_val (i32.load8_u (i32.add (local.get $src) (i32.const 2)))))
            (if (i32.and (i32.ge_s (local.get $h1) (i32.const 0)) (i32.ge_s (local.get $h2) (i32.const 0)))
              (then
                (local.set $b (i32.or (i32.shl (local.get $h1) (i32.const 4)) (local.get $h2)))
                (local.set $src (i32.add (local.get $src) (i32.const 2)))
              )
            )
          )
        )

        ;; Lowercase ASCII 'A'..'Z' -> 'a'..'z'
        (i32.and (i32.ge_u (local.get $b) (i32.const 65)) (i32.le_u (local.get $b) (i32.const 90)))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $b (i32.or (local.get $b) (i32.const 32)))
          )
        )

        (i32.store8 (local.get $dst) (local.get $b))
        (local.set $src (i32.add (local.get $src) (i32.const 1)))
        (local.set $dst (i32.add (local.get $dst) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )

    (i32.sub (local.get $dst) (global.get $NORM_BUF_BASE))
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 5: Hot Branch-Hinted Compressed-Alphabet 2D DFA Scanner
  ;;          Returns multi-value (match_count: i32, anomaly_score: i32, cat_mask: i32)
  ;; --------------------------------------------------------------------------
  (func $scan_2d_dfa (param $norm_len i32) (result i32 i32 i32)
    (local $ptr i32)
    (local $end i32)
    (local $state i32)
    (local $eq i32)
    (local $matches i32)
    (local $score i32)
    (local $catmask i32)
    (local $cnt i32)
    (local $eq_base i32)
    (local $dfa_base i32)
    (local $out_cnt_base i32)

    (local.set $ptr (global.get $NORM_BUF_BASE))
    (local.set $end (i32.add (local.get $ptr) (local.get $norm_len)))
    (local.set $state (i32.const 0))
    (local.set $matches (i32.const 0))
    (local.set $score (i32.const 0))
    (local.set $catmask (i32.const 0))
    (local.set $eq_base (global.get $EQ_CLASS_MAP))
    (local.set $dfa_base (global.get $DFA_BASE))
    (local.set $out_cnt_base (global.get $OUT_CNT_BASE))

    (block $scan_done
      (loop $scan_lp
        (i32.ge_u (local.get $ptr) (local.get $end))
        (@metadata.code.branch_hint "\00")
        (br_if $scan_done)

        ;; O(1) alphabet equivalence-class compression + 2D DFA transition
        (local.set $eq (i32.load8_u (i32.add (local.get $eq_base) (i32.load8_u (local.get $ptr)))))
        (local.set $state
          (i32.load16_u
            (i32.add
              (local.get $dfa_base)
              (i32.shl (i32.or (i32.shl (local.get $state) (i32.const 6)) (local.get $eq)) (i32.const 1)))))

        ;; Cold match branch: >99% of bytes in HTTP traffic produce zero rule hits
        (local.set $cnt (i32.load16_u (i32.add (local.get $out_cnt_base) (i32.shl (local.get $state) (i32.const 1)))))
        (i32.ne (local.get $cnt) (i32.const 0))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $matches (i32.add (local.get $matches) (local.get $cnt)))
            (local.set $score
              (i32.add
                (local.get $score)
                (i32.load16_u (i32.add (global.get $OUT_SCORE_BASE) (i32.shl (local.get $state) (i32.const 1))))))
            (local.set $catmask
              (i32.or
                (local.get $catmask)
                (i32.load8_u (i32.add (global.get $OUT_CAT_BASE) (local.get $state)))))
          )
        )

        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $scan_lp)
      )
    )

    (local.get $matches)
    (local.get $score)
    (local.get $catmask)
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 6: Tail-Call Dispatched WAF Verdict Handlers & Request Pipeline
  ;; --------------------------------------------------------------------------
  (func $inc_stat (param $slot i32) (param $delta i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $STATS_BASE) (i32.shl (local.get $slot) (i32.const 2))))
    (i32.store (local.get $addr) (i32.add (i32.load (local.get $addr)) (local.get $delta)))
  )

  (func $record_cat_hits (param $catmask i32)
    (local $k i32)
    (local.set $k (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $k) (i32.const 6)))
        (if (i32.and (local.get $catmask) (i32.shl (i32.const 1) (local.get $k)))
          (then (call $inc_stat (i32.add (i32.const 4) (local.get $k)) (i32.const 1)))
        )
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Verdict 0: ALLOW (clean traffic)
  (func $verdict_allow (type $verdict_fn)
    (call $inc_stat (i32.const 0) (i32.const 1))
    (return_call $process_request
      (i32.add (local.get 0) (i32.const 1))
      (call $fnv_mix (local.get 4) (i64.extend_i32_u (i32.or (i32.shl (local.get 0) (i32.const 4)) (i32.const 1)))))
  )

  ;; Verdict 1: LOG_NOTICE (low anomaly score 1..4)
  (func $verdict_log_notice (type $verdict_fn)
    (call $inc_stat (i32.const 1) (i32.const 1))
    (call $record_cat_hits (local.get 3))
    (return_call $process_request
      (i32.add (local.get 0) (i32.const 1))
      (call $fnv_mix
        (local.get 4)
        (i64.extend_i32_u
          (i32.or (i32.shl (local.get 2) (i32.const 12)) (i32.or (i32.shl (local.get 3) (i32.const 4)) (i32.const 2))))))
  )

  ;; Verdict 2: CHALLENGE (moderate OWASP anomaly score 5..9)
  (func $verdict_challenge (type $verdict_fn)
    (call $inc_stat (i32.const 2) (i32.const 1))
    (call $record_cat_hits (local.get 3))
    (return_call $process_request
      (i32.add (local.get 0) (i32.const 1))
      (call $fnv_mix
        (local.get 4)
        (i64.extend_i32_u
          (i32.or (i32.shl (local.get 1) (i32.const 16)) (i32.or (i32.shl (local.get 2) (i32.const 8)) (local.get 3))))))
  )

  ;; Verdict 3: BLOCK_CRITICAL (OWASP anomaly threshold >= 10)
  (func $verdict_block_critical (type $verdict_fn)
    (call $inc_stat (i32.const 3) (i32.const 1))
    (call $record_cat_hits (local.get 3))
    (return_call $process_request
      (i32.add (local.get 0) (i32.const 1))
      (call $fnv_mix
        (local.get 4)
        (i64.xor
          (i64.const 0x55aa55aa00000000)
          (i64.extend_i32_u
            (i32.or (i32.shl (local.get 1) (i32.const 18)) (i32.or (i32.shl (local.get 2) (i32.const 8)) (local.get 3)))))))
  )

  ;; Main tail-recursive request processing pipeline
  (func $process_request (param $req_idx i32) (param $acc i64) (result i64)
    (local $raw_len i32)
    (local $norm_len i32)
    (local $matches i32)
    (local $score i32)
    (local $catmask i32)
    (local $verdict i32)

    (i32.ge_u (local.get $req_idx) (global.get $NUM_REQUESTS))
    (@metadata.code.branch_hint "\00")
    (if (then (return (local.get $acc))))

    (local.set $raw_len (call $synth_http_request (local.get $req_idx)))
    (local.set $norm_len (call $normalize_http_payload (local.get $raw_len)))

    ;; Multi-value scan result
    (call $scan_2d_dfa (local.get $norm_len))
    (local.set $catmask)
    (local.set $score)
    (local.set $matches)

    ;; Classify OWASP CRS anomaly score -> verdict handler index
    (local.set $verdict (i32.const 0))
    (i32.gt_u (local.get $score) (i32.const 0))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (if (i32.ge_u (local.get $score) (i32.const 10))
          (then (local.set $verdict (i32.const 3)))
          (else
            (if (i32.ge_u (local.get $score) (i32.const 5))
              (then (local.set $verdict (i32.const 2)))
              (else (local.set $verdict (i32.const 1)))
            )
          )
        )
      )
    )

    ;; Zero-stack-growth tail-call dispatch to verdict handler
    (return_call_indirect $verdict_tbl (type $verdict_fn)
      (local.get $req_idx)
      (local.get $matches)
      (local.get $score)
      (local.get $catmask)
      (local.get $acc)
      (local.get $verdict)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark Entrypoint (100% Pure & Idempotent)
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $n_pats i32)
    (local $n_states i32)
    (local $acc i64)
    (local $i i32)
    (local $allow_cnt i32)
    (local $block_cnt i32)

    ;; Reset deterministic PRNG & stats counters
    (global.set $rng_state (i64.const 0x574146323034385f)) ;; "WAF2048_"
    (memory.fill (global.get $STATS_BASE) (i32.const 0) (i32.const 256))

    ;; 1. Expand 2,048 OWASP rules & compress alphabet to <=64 equivalence classes
    (local.set $n_pats (call $expand_patterns_and_compress_alphabet))

    ;; 2. Compile full compressed-alphabet 2D Aho-Corasick DFA
    (local.set $n_states (call $build_aho_corasick_2d_dfa))

    ;; 3. Scan 640 HTTP/1.1 requests via branch-hinted 2D DFA + tail-call verdicts
    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (local.get $n_pats))))
    (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (global.get $num_classes))))
    (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (local.get $n_states))))
    (local.set $acc (call $process_request (i32.const 0) (local.get $acc)))

    ;; Sanity check: must have both clean ALLOW traffic and detected attack traffic
    (local.set $allow_cnt (i32.load (global.get $STATS_BASE)))
    (local.set $block_cnt
      (i32.add
        (i32.load (i32.add (global.get $STATS_BASE) (i32.const 8)))
        (i32.load (i32.add (global.get $STATS_BASE) (i32.const 12)))))
    (if (i32.or (i32.lt_u (local.get $allow_cnt) (i32.const 200)) (i32.lt_u (local.get $block_cnt) (i32.const 50)))
      (then (unreachable))
    )

    ;; Fold all verdict & category counters into final FNV-1a checksum
    (local.set $i (i32.const 0))
    (block $stat_done
      (loop $stat_lp
        (br_if $stat_done (i32.ge_u (local.get $i) (i32.const 10)))
        (local.set $acc
          (call $fnv_mix
            (local.get $acc)
            (i64.extend_i32_u (i32.load (i32.add (global.get $STATS_BASE) (i32.shl (local.get $i) (i32.const 2)))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $stat_lp)
      )
    )

    (local.get $acc)
  )
)
