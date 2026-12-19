(module
  ;; ==========================================================================
  ;; High-Speed RFC 3986 URI Parser with Wasm 3.0 Branch-Hinting & GC Struct
  ;;
  ;; Parses HTTP/HTTPS (and general RFC 3986) URIs into a WasmGC component
  ;; slice struct ($uri_parts), optimizing hot ASCII unreserved / alphanumeric
  ;; scanning loops with (@metadata.code.branch_hint ...) against rare
  ;; percent-escapes (%XX), IPv6 literals, userinfo, and syntax errors.
  ;; ==========================================================================

  (type $uri_parts (struct
    (field $scheme_off   (mut i32))
    (field $scheme_len   (mut i32))
    (field $user_off     (mut i32))
    (field $user_len     (mut i32))
    (field $host_off     (mut i32))
    (field $host_len     (mut i32))
    (field $port         (mut i32))
    (field $path_off     (mut i32))
    (field $path_len     (mut i32))
    (field $query_off    (mut i32))
    (field $query_len    (mut i32))
    (field $frag_off     (mut i32))
    (field $frag_len     (mut i32))
    (field $pct_count    (mut i32))
    (field $seg_count    (mut i32))
    (field $dot_segs     (mut i32))
    (field $query_params (mut i32))
    (field $flags        (mut i32))  ;; bit0=has_auth bit1=https bit2=ipv6 bit3=explicit_port
    (field $err_code     (mut i32))  ;; 0=ok, >0=RFC3986 error code
    (field $canon_hash   (mut i64))  ;; canonical normalized component hash
  ))

  (memory 2)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0)
  ;; ==========================================================================
  (global $LUT_BASE i32 (i32.const 0))
  (global $CORPUS_BASE i32 (i32.mul (i32.const 16) (i32.const 32)))      ;; 512
  (global $SCRATCH_BASE i32 (i32.mul (i32.const 1024) (i32.const 16)))   ;; 16384
  (global $FNV64_OFFSET i64
    (i64.add
      (i64.mul (i64.const 7347990517828348321) (i64.const 2))
      (i64.const 1)))                                                    ;; 0xcbf29ce484222325
  (global $FNV64_PRIME i64
    (i64.add
      (i64.mul (i64.const 1099511627776) (i64.const 1))
      (i64.const 435)))                                                  ;; 0x100000001b3

  ;; ==========================================================================
  ;; RFC 3986 256-Byte Character Classification Lookup Table at offset 0
  ;;   bit 0 (0x01): ALPHA (A-Z, a-z)
  ;;   bit 1 (0x02): DIGIT (0-9)
  ;;   bit 2 (0x04): UNRESERVED_EXTRA (- . _ ~)
  ;;   bit 3 (0x08): SUB_DELIMS (! $ & ' ( ) * + , ; =)
  ;;   bit 4 (0x10): PCHAR_EXTRA (: @)
  ;;   bit 5 (0x20): SCHEME_EXTRA (+ - .)
  ;;   bit 6 (0x40): HEXDIG (0-9, A-F, a-f)
  ;;   bit 7 (0x80): QUERY_FRAG_EXTRA (/ ?)
  ;; ==========================================================================
  (data (i32.const 0)
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\08\00\00\08\00\08\08\08\08\08\28\08\24\24\80"
    "\42\42\42\42\42\42\42\42\42\42\10\08\00\08\00\80"
    "\10\41\41\41\41\41\41\01\01\01\01\01\01\01\01\01"
    "\01\01\01\01\01\01\01\01\01\01\01\00\00\00\00\04"
    "\00\41\41\41\41\41\41\01\01\01\01\01\01\01\01\01"
    "\01\01\01\01\01\01\01\01\01\01\01\00\00\00\04\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
  )

  ;; ==========================================================================
  ;; Embedded RFC 3986 HTTP/HTTPS URI Corpus at offset 512 (newline-delimited, NUL-terminated)
  ;; Covers REST APIs, CDN assets, percent-escapes, IPv6, IPv4, ports, userinfo,
  ;; dot-segments, OAuth query chains, mixed-case hosts, and malformed URIs.
  ;; ==========================================================================
  (data (i32.const 512)
    "https://api.github.com/repos/wasm-fyi/glorp/issues?state=open&per_page=100&sort=updated#top\n"
    "https://cdn.jsdelivr.net/npm/@wasm/runtime@3.0.1/dist/wasm-gc.min.js\n"
    "https://search.example.org/v2/items/caf%C3%A9%20latte?q=a%2Bb%3Dc&lang=en-US&tag=%7Ebeta\n"
    "http://[2001:db8:85a3::8a2e:370:7334]:8080/metrics/v1/scrape?format=prometheus&gzip=true\n"
    "http://192.168.1.42:9090/api/v1/query_range?start=1700000000&end=1700003600&step=15s\n"
    "https://deploy-bot:tok_9f8a%21@registry.internal.corp:8443/v2/images/sha256:abcd1234/manifests/latest\n"
    "https://DOCS.EXAMPLE.COM/a/b/c/./../../d/guide.html#section-4.2\n"
    "https://auth.cloud.example.io/oauth2/authorize?response_type=code&client_id=web_49281&redirect_uri=https%3A%2F%2Fapp.example.io%2Fcb&scope=openid%20profile%20email&state=xyz_987\n"
    "http://localhost:3000/graphql?operationName=GetBuildMatrix&variables=%7B%22tier%22%3A%22v3%22%7D\n"
    "https://s3.us-west-2.amazonaws.com/telemetry-archive-2026/year=2026/month=12/day=18/part-00042.parquet\n"
    "https://en.wikipedia.org/wiki/Uniform_Resource_Identifier#Generic_syntax\n"
    "https://pkg.go.dev/net/url@go1.26.0?tab=doc#ParseRequestURI\n"
    "https://crates.io/api/v1/crates/wasm-tools/1.260.0/download\n"
    "https://webassembly.github.io/spec/core/syntax/instructions.html#control-instructions\n"
    "http://mirrors.kernel.org/debian/pool/main/l/llvm-toolchain-23/clang-23_23.0.0_arm64.deb\n"
    "https://edge-router-07.eu-central.example.net/v3/cache/purge?keys=a,b,c&soft=1&region=fra\n"
    "https://storage.googleapis.com/wasm-benchmarks/v3/parsing/uri-branch-hint-scan/out.wasm?alt=media\n"
    "https://status.example.org/incidents/2026-12-18?filter=resolved&tz=UTC+00:00#timeline\n"
    "http://[::1]:8000/debug/pprof/profile?seconds=30\n"
    "https://SubDomain-01.Example-Corp.co.uk:443/api/v2/users/alice_smith/orders/2026~Q4;active=true?expand=items,shipping&currency=USD\n"
    "https://analytics.example.com/collect?v=2&tid=G-1234567890&cid=555.777&en=page_view&dl=https%3A%2F%2Fexample.com%2Fdocs%2Fintro\n"
    "https://repo.maven.apache.org/maven2/org/apache/commons/commons-lang3/3.14.0/commons-lang3-3.14.0.pom\n"
    "http://proxy.corp.local/pac/enterprise.pac?env=prod&dc=us-east-1\n"
    "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.12#n1024\n"
    "https://telemetry.wasm.fyi/ingest/v1/traces?batch=64&encoding=protobuf&compression=zstd\n"
    "https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;600;700&display=swap\n"
    "https://api.stripe.com/v1/checkout/sessions/cs_test_a1b2c3d4e5f6?expand[]=line_items&expand[]=customer\n"
    "https://broken.example.com/path/with/bad%2Gescape\n"
    "https://broken.example.com/truncated/pct%A\n"
    "http://overflow-port.example.com:99999/healthz\n"
    "http://[2001:db8::1/unclosed-ipv6\n"
    "123invalid://bad-scheme.example.com/test\n"
    "https://bad host.example.com/space-in-host\n"
    "https://api.example.com/v1/nodes/alpha-beta_gamma.delta~01/children/leaf-99?limit=50&offset=200#end\n"
    "\00"
  )

  ;; ==========================================================================
  ;; Helper: Mix byte into FNV-1a 64-bit hash
  ;; ==========================================================================
  (func $fnv_mix_byte (param $h i64) (param $b i32) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (i64.extend_i32_u (local.get $b)))
      (global.get $FNV64_PRIME))
  )

  (func $fnv_mix_i32 (param $h i64) (param $v i32) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (i64.extend_i32_u (local.get $v)))
      (global.get $FNV64_PRIME))
  )

  ;; ==========================================================================
  ;; Helper: Decode hex digit (assumes HEXDIG bit 0x40 already verified)
  ;; ==========================================================================
  (func $hex_val (param $c i32) (result i32)
    (i32.le_u (local.get $c) (i32.const 57)) ;; '9'
    (@metadata.code.branch_hint "\01")
    (if (result i32)
      (then (i32.sub (local.get $c) (i32.const 48)))
      (else
        (i32.add
          (i32.sub (i32.or (local.get $c) (i32.const 32)) (i32.const 97))
          (i32.const 10))))
  )

  ;; ==========================================================================
  ;; Helper: Decode %XX at pos, returning decoded byte or -1 on error
  ;; ==========================================================================
  (func $decode_pct (param $pos i32) (param $end i32) (result i32)
    (local $h1 i32)
    (local $h2 i32)
    ;; Must have at least 2 hex bytes following '%'
    (i32.gt_u (i32.add (local.get $pos) (i32.const 2)) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const -1))))

    (local.set $h1 (i32.load8_u (i32.add (local.get $pos) (i32.const 1))))
    (local.set $h2 (i32.load8_u (i32.add (local.get $pos) (i32.const 2))))

    (i32.eqz
      (i32.and
        (i32.and
          (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $h1)))
          (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $h2))))
        (i32.const 64))) ;; HEXDIG
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const -1))))

    (i32.or
      (i32.shl (call $hex_val (local.get $h1)) (i32.const 4))
      (call $hex_val (local.get $h2)))
  )

  ;; ==========================================================================
  ;; Core RFC 3986 URI Parser -> WasmGC $uri_parts
  ;; ==========================================================================
  (func $parse_uri (param $start i32) (param $end i32) (result (ref $uri_parts))
    (local $parts (ref $uri_parts))
    (local $p i32)
    (local $c i32)
    (local $cls i32)
    (local $h i64)
    (local $auth_end i32)
    (local $at_pos i32)
    (local $host_start i32)
    (local $host_end i32)
    (local $port_acc i32)
    (local $pct_byte i32)
    (local $seg_start i32)
    (local $seg_len i32)
    (local $scheme_len i32)
    (local $is_https i32)

    (local.set $parts
      (struct.new $uri_parts
        (i32.const 0) (i32.const 0)   ;; scheme
        (i32.const 0) (i32.const 0)   ;; userinfo
        (i32.const 0) (i32.const 0)   ;; host
        (i32.const 0)                 ;; port
        (i32.const 0) (i32.const 0)   ;; path
        (i32.const 0) (i32.const 0)   ;; query
        (i32.const 0) (i32.const 0)   ;; fragment
        (i32.const 0)                 ;; pct_count
        (i32.const 0)                 ;; seg_count
        (i32.const 0)                 ;; dot_segs
        (i32.const 0)                 ;; query_params
        (i32.const 0)                 ;; flags
        (i32.const 0)                 ;; err_code
        (global.get $FNV64_OFFSET)))  ;; canon_hash

    (local.set $p (local.get $start))
    (local.set $h (global.get $FNV64_OFFSET))

    ;; Empty URI check (rare)
    (i32.ge_u (local.get $p) (local.get $end))
    (@metadata.code.branch_hint "\00")
    (if (then
      (struct.set $uri_parts $err_code (local.get $parts) (i32.const 1))
      (return (local.get $parts))
    ))

    ;; ------------------------------------------------------------------------
    ;; 1. SCHEME: ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"
    ;; ------------------------------------------------------------------------
    (local.set $c (i32.load8_u (local.get $p)))
    (local.set $cls (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $c))))
    ;; First scheme char must be ALPHA (almost always true)
    (i32.eqz (i32.and (local.get $cls) (i32.const 1)))
    (@metadata.code.branch_hint "\00")
    (if (then
      (struct.set $uri_parts $err_code (local.get $parts) (i32.const 2))
      (return (local.get $parts))
    ))

    (local.set $h (call $fnv_mix_byte (local.get $h) (i32.or (local.get $c) (i32.const 32))))
    (local.set $p (i32.add (local.get $p) (i32.const 1)))

    (block $scheme_done
      (loop $scheme_loop
        (i32.ge_u (local.get $p) (local.get $end))
        (@metadata.code.branch_hint "\00")
        (if (then
          (struct.set $uri_parts $err_code (local.get $parts) (i32.const 3))
          (return (local.get $parts))
        ))

        (local.set $c (i32.load8_u (local.get $p)))
        ;; Fast path: lowercase ASCII alpha (most chars of "http"/"https")
        (i32.le_u (i32.sub (local.get $c) (i32.const 97)) (i32.const 25))
        (@metadata.code.branch_hint "\01")
        (if (then
          (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
          (local.set $p (i32.add (local.get $p) (i32.const 1)))
          (br $scheme_loop)
        ))

        ;; Colon ends scheme
        (i32.eq (local.get $c) (i32.const 58)) ;; ':'
        (@metadata.code.branch_hint "\01")
        (if (then (br $scheme_done)))

        ;; Rare uppercase / digit / + / - / . in scheme
        (local.set $cls (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $c))))
        (i32.and (local.get $cls) (i32.const 35)) ;; ALPHA|DIGIT|SCHEME_EXTRA
        (@metadata.code.branch_hint "\01")
        (if (then
          ;; Lowercase ASCII uppercase letters
          (i32.and (local.get $cls) (i32.const 1))
          (@metadata.code.branch_hint "\00")
          (if (then (local.set $c (i32.or (local.get $c) (i32.const 32)))))
          (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
          (local.set $p (i32.add (local.get $p) (i32.const 1)))
          (br $scheme_loop)
        ))

        ;; Invalid scheme character
        (struct.set $uri_parts $err_code (local.get $parts) (i32.const 4))
        (return (local.get $parts))
      )
    )

    (local.set $scheme_len (i32.sub (local.get $p) (local.get $start)))
    (struct.set $uri_parts $scheme_off (local.get $parts) (local.get $start))
    (struct.set $uri_parts $scheme_len (local.get $parts) (local.get $scheme_len))

    ;; Detect https vs http for default port
    (local.set $is_https (i32.const 0))
    (i32.eq (local.get $scheme_len) (i32.const 5))
    (@metadata.code.branch_hint "\01")
    (if (then
      (i32.eq
        (i32.or (i32.load8_u (i32.add (local.get $start) (i32.const 4))) (i32.const 32))
        (i32.const 115)) ;; 's'
      (@metadata.code.branch_hint "\01")
      (if (then
        (local.set $is_https (i32.const 1))
        (struct.set $uri_parts $port (local.get $parts) (i32.const 443))
        (struct.set $uri_parts $flags (local.get $parts)
          (i32.or (struct.get $uri_parts $flags (local.get $parts)) (i32.const 2)))
      ))
    ) (else
      (i32.eq (local.get $scheme_len) (i32.const 4))
      (@metadata.code.branch_hint "\01")
      (if (then
        (struct.set $uri_parts $port (local.get $parts) (i32.const 80))
      ))
    ))

    ;; Skip ':'
    (local.set $p (i32.add (local.get $p) (i32.const 1)))
    (local.set $h (call $fnv_mix_byte (local.get $h) (i32.const 58)))

    ;; ------------------------------------------------------------------------
    ;; 2. AUTHORITY: "//" [ userinfo "@" ] host [ ":" port ]
    ;; ------------------------------------------------------------------------
    (i32.and
      (i32.le_u (i32.add (local.get $p) (i32.const 2)) (local.get $end))
      (i32.and
        (i32.eq (i32.load8_u (local.get $p)) (i32.const 47))
        (i32.eq (i32.load8_u (i32.add (local.get $p) (i32.const 1))) (i32.const 47))))
    (@metadata.code.branch_hint "\01")
    (if (then
      (struct.set $uri_parts $flags (local.get $parts)
        (i32.or (struct.get $uri_parts $flags (local.get $parts)) (i32.const 1)))
      (local.set $p (i32.add (local.get $p) (i32.const 2)))

      ;; Pre-scan authority extent and locate rare '@' userinfo separator
      (local.set $auth_end (local.get $p))
      (local.set $at_pos (i32.const -1))
      (block $auth_scan_done
        (loop $auth_scan
          (i32.ge_u (local.get $auth_end) (local.get $end))
          (@metadata.code.branch_hint "\00")
          (br_if $auth_scan_done)
          (local.set $c (i32.load8_u (local.get $auth_end)))
          ;; Fast check: common host bytes (not '/', '?', '#', '@')
          (i32.and
            (i32.ne (local.get $c) (i32.const 47))   ;; '/'
            (i32.and
              (i32.ne (local.get $c) (i32.const 63)) ;; '?'
              (i32.and
                (i32.ne (local.get $c) (i32.const 35)) ;; '#'
                (i32.ne (local.get $c) (i32.const 64))))) ;; '@'
          (@metadata.code.branch_hint "\01")
          (if (then
            (local.set $auth_end (i32.add (local.get $auth_end) (i32.const 1)))
            (br $auth_scan)
          ))
          (i32.eq (local.get $c) (i32.const 64)) ;; '@' rare userinfo
          (@metadata.code.branch_hint "\00")
          (if (then
            (local.set $at_pos (local.get $auth_end))
            (local.set $auth_end (i32.add (local.get $auth_end) (i32.const 1)))
            (br $auth_scan)
          ))
          (br $auth_scan_done)
        )
      )

      ;; 2a. Rare userinfo validation (when '@' was seen)
      (i32.ge_s (local.get $at_pos) (i32.const 0))
      (@metadata.code.branch_hint "\00")
      (if (then
        (struct.set $uri_parts $user_off (local.get $parts) (local.get $p))
        (struct.set $uri_parts $user_len (local.get $parts) (i32.sub (local.get $at_pos) (local.get $p)))
        (block $user_done
          (loop $user_loop
            (i32.ge_u (local.get $p) (local.get $at_pos))
            (@metadata.code.branch_hint "\00")
            (br_if $user_done)
            (local.set $c (i32.load8_u (local.get $p)))
            (local.set $cls (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $c))))
            ;; Unreserved fast path
            (i32.and (local.get $cls) (i32.const 7))
            (@metadata.code.branch_hint "\01")
            (if (then
              (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
              (local.set $p (i32.add (local.get $p) (i32.const 1)))
              (br $user_loop)
            ))
            ;; Rare percent-escape in userinfo
            (i32.eq (local.get $c) (i32.const 37))
            (@metadata.code.branch_hint "\00")
            (if (then
              (local.set $pct_byte (call $decode_pct (local.get $p) (local.get $at_pos)))
              (i32.lt_s (local.get $pct_byte) (i32.const 0))
              (@metadata.code.branch_hint "\00")
              (if (then
                (struct.set $uri_parts $err_code (local.get $parts) (i32.const 5))
                (return (local.get $parts))
              ))
              (struct.set $uri_parts $pct_count (local.get $parts)
                (i32.add (struct.get $uri_parts $pct_count (local.get $parts)) (i32.const 1)))
              (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $pct_byte)))
              (local.set $p (i32.add (local.get $p) (i32.const 3)))
              (br $user_loop)
            ))
            ;; Sub-delims or ':' allowed in userinfo
            (i32.or (i32.and (local.get $cls) (i32.const 8)) (i32.eq (local.get $c) (i32.const 58)))
            (@metadata.code.branch_hint "\01")
            (if (then
              (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
              (local.set $p (i32.add (local.get $p) (i32.const 1)))
              (br $user_loop)
            ))
            (struct.set $uri_parts $err_code (local.get $parts) (i32.const 6))
            (return (local.get $parts))
          )
        )
        ;; Skip '@'
        (local.set $p (i32.add (local.get $at_pos) (i32.const 1)))
      ))

      ;; 2b. Host: IPv6 literal [...] (rare) vs reg-name / IPv4 (common fast path)
      (local.set $host_start (local.get $p))
      (i32.and
        (i32.lt_u (local.get $p) (local.get $auth_end))
        (i32.eq (i32.load8_u (local.get $p)) (i32.const 91))) ;; '['
      (@metadata.code.branch_hint "\00")
      (if (then
        ;; Rare IPv6 / IP-literal path
        (struct.set $uri_parts $flags (local.get $parts)
          (i32.or (struct.get $uri_parts $flags (local.get $parts)) (i32.const 4)))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (block $ipv6_done
          (loop $ipv6_loop
            (i32.ge_u (local.get $p) (local.get $auth_end))
            (@metadata.code.branch_hint "\00")
            (if (then
              ;; Unclosed '['
              (struct.set $uri_parts $err_code (local.get $parts) (i32.const 7))
              (return (local.get $parts))
            ))
            (local.set $c (i32.load8_u (local.get $p)))
            (i32.eq (local.get $c) (i32.const 93)) ;; ']'
            (@metadata.code.branch_hint "\00")
            (if (then
              (local.set $p (i32.add (local.get $p) (i32.const 1)))
              (local.set $host_end (local.get $p))
              (br $ipv6_done)
            ))
            (local.set $cls (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $c))))
            ;; HEXDIG | ':' | '.'
            (i32.or
              (i32.and (local.get $cls) (i32.const 64))
              (i32.or (i32.eq (local.get $c) (i32.const 58)) (i32.eq (local.get $c) (i32.const 46))))
            (@metadata.code.branch_hint "\01")
            (if (then
              (i32.and (local.get $cls) (i32.const 1))
              (@metadata.code.branch_hint "\00")
              (if (then (local.set $c (i32.or (local.get $c) (i32.const 32)))))
              (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
              (local.set $p (i32.add (local.get $p) (i32.const 1)))
              (br $ipv6_loop)
            ))
            (struct.set $uri_parts $err_code (local.get $parts) (i32.const 8))
            (return (local.get $parts))
          )
        )
      ) (else
        ;; Common ASCII reg-name / IPv4 fast path
        (block $host_done
          (loop $host_loop
            (i32.ge_u (local.get $p) (local.get $auth_end))
            (@metadata.code.branch_hint "\00")
            (if (then
              (local.set $host_end (local.get $p))
              (br $host_done)
            ))
            (local.set $c (i32.load8_u (local.get $p)))
            ;; Hot fast-path: lowercase ASCII, digits, '.', '-'
            (local.set $cls (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $c))))
            (i32.and (local.get $cls) (i32.const 7)) ;; UNRESERVED (ALPHA|DIGIT|-._~)
            (@metadata.code.branch_hint "\01")
            (if (then
              ;; Normalize uppercase host letters to lowercase per RFC 3986 §6.2.2.1
              (i32.le_u (i32.sub (local.get $c) (i32.const 65)) (i32.const 25))
              (@metadata.code.branch_hint "\00")
              (if (then (local.set $c (i32.or (local.get $c) (i32.const 32)))))
              (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
              (local.set $p (i32.add (local.get $p) (i32.const 1)))
              (br $host_loop)
            ))
            ;; Port delimiter ':'
            (i32.eq (local.get $c) (i32.const 58))
            (@metadata.code.branch_hint "\00")
            (if (then
              (local.set $host_end (local.get $p))
              (br $host_done)
            ))
            ;; Rare percent-escape in reg-name
            (i32.eq (local.get $c) (i32.const 37))
            (@metadata.code.branch_hint "\00")
            (if (then
              (local.set $pct_byte (call $decode_pct (local.get $p) (local.get $auth_end)))
              (i32.lt_s (local.get $pct_byte) (i32.const 0))
              (@metadata.code.branch_hint "\00")
              (if (then
                (struct.set $uri_parts $err_code (local.get $parts) (i32.const 9))
                (return (local.get $parts))
              ))
              (struct.set $uri_parts $pct_count (local.get $parts)
                (i32.add (struct.get $uri_parts $pct_count (local.get $parts)) (i32.const 1)))
              (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $pct_byte)))
              (local.set $p (i32.add (local.get $p) (i32.const 3)))
              (br $host_loop)
            ))
            ;; Sub-delims allowed in reg-name
            (i32.and (local.get $cls) (i32.const 8))
            (@metadata.code.branch_hint "\00")
            (if (then
              (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
              (local.set $p (i32.add (local.get $p) (i32.const 1)))
              (br $host_loop)
            ))
            ;; Invalid host character (e.g. space)
            (struct.set $uri_parts $err_code (local.get $parts) (i32.const 10))
            (return (local.get $parts))
          )
        )
      ))

      (struct.set $uri_parts $host_off (local.get $parts) (local.get $host_start))
      (struct.set $uri_parts $host_len (local.get $parts) (i32.sub (local.get $host_end) (local.get $host_start)))

      ;; 2c. Optional Port ":DIGIT*" (rare on default HTTP/HTTPS URLs)
      (i32.lt_u (local.get $p) (local.get $auth_end))
      (@metadata.code.branch_hint "\00")
      (if (then
        (i32.ne (i32.load8_u (local.get $p)) (i32.const 58))
        (@metadata.code.branch_hint "\00")
        (if (then
          (struct.set $uri_parts $err_code (local.get $parts) (i32.const 11))
          (return (local.get $parts))
        ))
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (local.set $port_acc (i32.const 0))
        (struct.set $uri_parts $flags (local.get $parts)
          (i32.or (struct.get $uri_parts $flags (local.get $parts)) (i32.const 8)))
        (block $port_done
          (loop $port_loop
            (i32.ge_u (local.get $p) (local.get $auth_end))
            (@metadata.code.branch_hint "\00")
            (br_if $port_done)
            (local.set $c (i32.sub (i32.load8_u (local.get $p)) (i32.const 48)))
            (i32.gt_u (local.get $c) (i32.const 9))
            (@metadata.code.branch_hint "\00")
            (if (then
              (struct.set $uri_parts $err_code (local.get $parts) (i32.const 12))
              (return (local.get $parts))
            ))
            (local.set $port_acc (i32.add (i32.mul (local.get $port_acc) (i32.const 10)) (local.get $c)))
            (i32.gt_u (local.get $port_acc) (i32.const 65535))
            (@metadata.code.branch_hint "\00")
            (if (then
              (struct.set $uri_parts $err_code (local.get $parts) (i32.const 13))
              (return (local.get $parts))
            ))
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br $port_loop)
          )
        )
        (struct.set $uri_parts $port (local.get $parts) (local.get $port_acc))
      ))
      (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $port (local.get $parts))))
    ))

    ;; ------------------------------------------------------------------------
    ;; 3. PATH: *( pchar / "/" )
    ;; Hot loop annotated with branch-hinting for unreserved ASCII & '/' vs
    ;; rare %XX percent-escapes and sub-delims. Also counts segments & dot-segments.
    ;; ------------------------------------------------------------------------
    (struct.set $uri_parts $path_off (local.get $parts) (local.get $p))
    (local.set $seg_start (local.get $p))

    (block $path_done
      (loop $path_loop
        (i32.ge_u (local.get $p) (local.get $end))
        (@metadata.code.branch_hint "\00")
        (br_if $path_done)

        (local.set $c (i32.load8_u (local.get $p)))
        (local.set $cls (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $c))))

        ;; HOT FAST PATH: ASCII unreserved char (ALPHA / DIGIT / - . _ ~)
        (i32.and (local.get $cls) (i32.const 7))
        (@metadata.code.branch_hint "\01")
        (if (then
          (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
          (local.set $p (i32.add (local.get $p) (i32.const 1)))
          (br $path_loop)
        ))

        ;; Path segment separator '/'
        (i32.eq (local.get $c) (i32.const 47))
        (@metadata.code.branch_hint "\01")
        (if (then
          ;; Inspect completed segment for '.' or '..' dot-segments
          (local.set $seg_len (i32.sub (local.get $p) (local.get $seg_start)))
          (i32.gt_u (local.get $seg_len) (i32.const 0))
          (@metadata.code.branch_hint "\01")
          (if (then
            (struct.set $uri_parts $seg_count (local.get $parts)
              (i32.add (struct.get $uri_parts $seg_count (local.get $parts)) (i32.const 1)))
            (i32.and
              (i32.le_u (local.get $seg_len) (i32.const 2))
              (i32.eq (i32.load8_u (local.get $seg_start)) (i32.const 46))) ;; '.'
            (@metadata.code.branch_hint "\00")
            (if (then
              (i32.or
                (i32.eq (local.get $seg_len) (i32.const 1))
                (i32.eq (i32.load8_u (i32.add (local.get $seg_start) (i32.const 1))) (i32.const 46)))
              (@metadata.code.branch_hint "\01")
              (if (then
                (struct.set $uri_parts $dot_segs (local.get $parts)
                  (i32.add (struct.get $uri_parts $dot_segs (local.get $parts)) (i32.const 1)))
              ))
            ))
          ))
          (local.set $h (call $fnv_mix_byte (local.get $h) (i32.const 47)))
          (local.set $p (i32.add (local.get $p) (i32.const 1)))
          (local.set $seg_start (local.get $p))
          (br $path_loop)
        ))

        ;; Query '?' or Fragment '#' ends path
        (i32.or (i32.eq (local.get $c) (i32.const 63)) (i32.eq (local.get $c) (i32.const 35)))
        (@metadata.code.branch_hint "\01")
        (if (then (br $path_done)))

        ;; RARE PATH: percent-escape %XX
        (i32.eq (local.get $c) (i32.const 37))
        (@metadata.code.branch_hint "\00")
        (if (then
          (local.set $pct_byte (call $decode_pct (local.get $p) (local.get $end)))
          (i32.lt_s (local.get $pct_byte) (i32.const 0))
          (@metadata.code.branch_hint "\00")
          (if (then
            (struct.set $uri_parts $err_code (local.get $parts) (i32.const 14))
            (return (local.get $parts))
          ))
          (struct.set $uri_parts $pct_count (local.get $parts)
            (i32.add (struct.get $uri_parts $pct_count (local.get $parts)) (i32.const 1)))
          ;; RFC 3986 §6.2.2.2: normalize percent-encoded unreserved octets into canonical hash
          (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $pct_byte)))
          (local.set $p (i32.add (local.get $p) (i32.const 3)))
          (br $path_loop)
        ))

        ;; Rare pchar extras: sub-delims / ':' / '@'
        (i32.and (local.get $cls) (i32.const 24))
        (@metadata.code.branch_hint "\01")
        (if (then
          (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
          (local.set $p (i32.add (local.get $p) (i32.const 1)))
          (br $path_loop)
        ))

        ;; Invalid path character
        (struct.set $uri_parts $err_code (local.get $parts) (i32.const 15))
        (return (local.get $parts))
      )
    )

    ;; Final trailing path segment
    (local.set $seg_len (i32.sub (local.get $p) (local.get $seg_start)))
    (i32.gt_u (local.get $seg_len) (i32.const 0))
    (@metadata.code.branch_hint "\01")
    (if (then
      (struct.set $uri_parts $seg_count (local.get $parts)
        (i32.add (struct.get $uri_parts $seg_count (local.get $parts)) (i32.const 1)))
    ))
    (struct.set $uri_parts $path_len (local.get $parts)
      (i32.sub (local.get $p) (struct.get $uri_parts $path_off (local.get $parts))))

    ;; ------------------------------------------------------------------------
    ;; 4. QUERY: "?" *( pchar / "/" / "?" )
    ;; ------------------------------------------------------------------------
    (i32.and
      (i32.lt_u (local.get $p) (local.get $end))
      (i32.eq (i32.load8_u (local.get $p)) (i32.const 63))) ;; '?'
    (@metadata.code.branch_hint "\01")
    (if (then
      (local.set $p (i32.add (local.get $p) (i32.const 1)))
      (struct.set $uri_parts $query_off (local.get $parts) (local.get $p))
      (struct.set $uri_parts $query_params (local.get $parts) (i32.const 1))

      (block $query_done
        (loop $query_loop
          (i32.ge_u (local.get $p) (local.get $end))
          (@metadata.code.branch_hint "\00")
          (br_if $query_done)

          (local.set $c (i32.load8_u (local.get $p)))
          (local.set $cls (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $c))))

          ;; HOT FAST PATH: ASCII unreserved char
          (i32.and (local.get $cls) (i32.const 7))
          (@metadata.code.branch_hint "\01")
          (if (then
            (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br $query_loop)
          ))

          ;; Common query delimiters: '=' or '&'
          (i32.eq (local.get $c) (i32.const 38)) ;; '&'
          (@metadata.code.branch_hint "\01")
          (if (then
            (struct.set $uri_parts $query_params (local.get $parts)
              (i32.add (struct.get $uri_parts $query_params (local.get $parts)) (i32.const 1)))
            (local.set $h (call $fnv_mix_byte (local.get $h) (i32.const 38)))
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br $query_loop)
          ))

          ;; Fragment '#' ends query
          (i32.eq (local.get $c) (i32.const 35))
          (@metadata.code.branch_hint "\00")
          (if (then (br $query_done)))

          ;; RARE PATH: percent-escape %XX in query
          (i32.eq (local.get $c) (i32.const 37))
          (@metadata.code.branch_hint "\00")
          (if (then
            (local.set $pct_byte (call $decode_pct (local.get $p) (local.get $end)))
            (i32.lt_s (local.get $pct_byte) (i32.const 0))
            (@metadata.code.branch_hint "\00")
            (if (then
              (struct.set $uri_parts $err_code (local.get $parts) (i32.const 16))
              (return (local.get $parts))
            ))
            (struct.set $uri_parts $pct_count (local.get $parts)
              (i32.add (struct.get $uri_parts $pct_count (local.get $parts)) (i32.const 1)))
            (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $pct_byte)))
            (local.set $p (i32.add (local.get $p) (i32.const 3)))
            (br $query_loop)
          ))

          ;; Other valid query chars: sub-delims (incl '='), ':', '@', '/', '?', '[', ']' (common in REST APIs like Stripe)
          (i32.or
            (i32.and (local.get $cls) (i32.const 152)) ;; SUB_DELIMS(8)|PCHAR_EXTRA(16)|QUERY_FRAG_EXTRA(128)
            (i32.or (i32.eq (local.get $c) (i32.const 91)) (i32.eq (local.get $c) (i32.const 93))))
          (@metadata.code.branch_hint "\01")
          (if (then
            (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br $query_loop)
          ))

          ;; Invalid query byte
          (struct.set $uri_parts $err_code (local.get $parts) (i32.const 17))
          (return (local.get $parts))
        )
      )
      (struct.set $uri_parts $query_len (local.get $parts)
        (i32.sub (local.get $p) (struct.get $uri_parts $query_off (local.get $parts))))
    ))

    ;; ------------------------------------------------------------------------
    ;; 5. FRAGMENT: "#" *( pchar / "/" / "?" )
    ;; ------------------------------------------------------------------------
    (i32.and
      (i32.lt_u (local.get $p) (local.get $end))
      (i32.eq (i32.load8_u (local.get $p)) (i32.const 35))) ;; '#'
    (@metadata.code.branch_hint "\00")
    (if (then
      (local.set $p (i32.add (local.get $p) (i32.const 1)))
      (struct.set $uri_parts $frag_off (local.get $parts) (local.get $p))
      (block $frag_done
        (loop $frag_loop
          (i32.ge_u (local.get $p) (local.get $end))
          (@metadata.code.branch_hint "\00")
          (br_if $frag_done)

          (local.set $c (i32.load8_u (local.get $p)))
          (local.set $cls (i32.load8_u (i32.add (global.get $LUT_BASE) (local.get $c))))

          ;; HOT FAST PATH: unreserved ASCII
          (i32.and (local.get $cls) (i32.const 7))
          (@metadata.code.branch_hint "\01")
          (if (then
            (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br $frag_loop)
          ))

          ;; RARE percent-escape
          (i32.eq (local.get $c) (i32.const 37))
          (@metadata.code.branch_hint "\00")
          (if (then
            (local.set $pct_byte (call $decode_pct (local.get $p) (local.get $end)))
            (i32.lt_s (local.get $pct_byte) (i32.const 0))
            (@metadata.code.branch_hint "\00")
            (if (then
              (struct.set $uri_parts $err_code (local.get $parts) (i32.const 18))
              (return (local.get $parts))
            ))
            (struct.set $uri_parts $pct_count (local.get $parts)
              (i32.add (struct.get $uri_parts $pct_count (local.get $parts)) (i32.const 1)))
            (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $pct_byte)))
            (local.set $p (i32.add (local.get $p) (i32.const 3)))
            (br $frag_loop)
          ))

          (i32.and (local.get $cls) (i32.const 152))
          (@metadata.code.branch_hint "\01")
          (if (then
            (local.set $h (call $fnv_mix_byte (local.get $h) (local.get $c)))
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br $frag_loop)
          ))

          (struct.set $uri_parts $err_code (local.get $parts) (i32.const 19))
          (return (local.get $parts))
        )
      )
      (struct.set $uri_parts $frag_len (local.get $parts)
        (i32.sub (local.get $p) (struct.get $uri_parts $frag_off (local.get $parts))))
    ))

    (struct.set $uri_parts $canon_hash (local.get $parts) (local.get $h))
    (local.get $parts)
  )

  ;; ==========================================================================
  ;; Fold a parsed WasmGC $uri_parts struct into the running 64-bit checksum
  ;; ==========================================================================
  (func $fold_parts (param $acc i64) (param $u (ref $uri_parts)) (result i64)
    (local $h i64)
    (local.set $h (local.get $acc))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $err_code (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $scheme_len (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $user_len (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $host_len (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $port (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $path_len (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $query_len (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $frag_len (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $pct_count (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $seg_count (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $dot_segs (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $query_params (local.get $u))))
    (local.set $h (call $fnv_mix_i32 (local.get $h) (struct.get $uri_parts $flags (local.get $u))))
    (i64.mul
      (i64.xor (local.get $h) (struct.get $uri_parts $canon_hash (local.get $u)))
      (global.get $FNV64_PRIME))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (pure, idempotent, zero imports)
  ;; Stages mutated copies of the corpus across 80 rounds via bulk-memory
  ;; memory.copy so every round parses ~34 varied URIs (~2,720 URI parses).
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $round i32)
    (local $p i32)
    (local $line_start i32)
    (local $line_len i32)
    (local $dst i32)
    (local $c i32)
    (local $parts (ref $uri_parts))
    (local $valid_count i32)
    (local $err_count i32)

    (local.set $acc (global.get $FNV64_OFFSET))
    (local.set $valid_count (i32.const 0))
    (local.set $err_count (i32.const 0))
    (local.set $round (i32.const 0))

    (block $rounds_done
      (loop $rounds_loop
        (i32.ge_u (local.get $round) (i32.const 80))
        (@metadata.code.branch_hint "\00")
        (br_if $rounds_done)

        (local.set $p (global.get $CORPUS_BASE))
        (block $corpus_done
          (loop $corpus_loop
            (local.set $c (i32.load8_u (local.get $p)))
            (i32.eqz (local.get $c))
            (@metadata.code.branch_hint "\00")
            (br_if $corpus_done)

            (local.set $line_start (local.get $p))
            (block $eol
              (loop $find_eol
                (local.set $c (i32.load8_u (local.get $p)))
                (i32.or (i32.eq (local.get $c) (i32.const 10)) (i32.eqz (local.get $c)))
                (@metadata.code.branch_hint "\00")
                (br_if $eol)
                (local.set $p (i32.add (local.get $p) (i32.const 1)))
                (br $find_eol)
              )
            )
            (local.set $line_len (i32.sub (local.get $p) (local.get $line_start)))

            ;; Stage URI into scratch memory with bulk-memory copy + deterministic round tag
            (local.set $dst (global.get $SCRATCH_BASE))
            (memory.copy (local.get $dst) (local.get $line_start) (local.get $line_len))

            ;; On rounds > 0, append a deterministic ASCII suffix without introducing a duplicate '#'
            (i32.and
              (i32.gt_u (local.get $round) (i32.const 0))
              (i32.lt_u (local.get $line_len) (i32.const 200)))
            (@metadata.code.branch_hint "\01")
            (if (then
              ;; Append "-a0" unreserved characters to the trailing component (path/query/fragment)
              (i32.store8 (i32.add (local.get $dst) (local.get $line_len)) (i32.const 45)) ;; '-'
              (i32.store8 (i32.add (local.get $dst) (i32.add (local.get $line_len) (i32.const 1)))
                (i32.add (i32.const 97) (i32.and (local.get $round) (i32.const 15))))
              (i32.store8 (i32.add (local.get $dst) (i32.add (local.get $line_len) (i32.const 2)))
                (i32.add (i32.const 48) (i32.rem_u (local.get $round) (i32.const 10))))
              (local.set $line_len (i32.add (local.get $line_len) (i32.const 3)))
            ))

            (local.set $parts
              (call $parse_uri (local.get $dst) (i32.add (local.get $dst) (local.get $line_len))))
            (i32.eqz (struct.get $uri_parts $err_code (local.get $parts)))
            (@metadata.code.branch_hint "\01")
            (if (then
              (local.set $valid_count (i32.add (local.get $valid_count) (i32.const 1)))
            ) (else
              (local.set $err_count (i32.add (local.get $err_count) (i32.const 1)))
            ))

            (local.set $acc (call $fold_parts (local.get $acc) (local.get $parts)))

            (i32.eq (i32.load8_u (local.get $p)) (i32.const 10))
            (@metadata.code.branch_hint "\01")
            (if (then (local.set $p (i32.add (local.get $p) (i32.const 1)))))
            (br $corpus_loop)
          )
        )

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $rounds_loop)
      )
    )

    ;; Fold aggregate valid/error counts to confirm exact parsing classification
    (local.set $acc (call $fnv_mix_i32 (local.get $acc) (local.get $valid_count)))
    (local.set $acc (call $fnv_mix_i32 (local.get $acc) (local.get $err_count)))
    (local.get $acc)
  )
)
