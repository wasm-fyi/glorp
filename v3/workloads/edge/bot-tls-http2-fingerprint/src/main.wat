(module
  ;; ==========================================================================
  ;; bot-tls-http2-fingerprint: Wasm 3.0 Edge Akamai H2 + TLS Bot Scorer
  ;;
  ;; Algorithm:
  ;;   Parses wire-format TLS ClientHello (version, cipher suites, extensions,
  ;;   GREASE, ALPN/SNI) and HTTP/2 connection prefaces (SETTINGS frame pair
  ;;   order, WINDOW_UPDATE, PRIORITY, pseudo-header permutation), extracts a
  ;;   16-feature behavioral + Akamai/JA4 mismatch vector, and evaluates a
  ;;   hybrid relaxed-SIMD 4-head linear classifier + 4-tree GBDT scoring
  ;;   ensemble across 2,048 simulated edge connections.
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - relaxed-simd        (i32x4.relaxed_dot_i8x16_i7x16_add_s,
  ;;                          i8x16.relaxed_laneselect,
  ;;                          i32x4.relaxed_laneselect)
  ;;   - simd128             (v128 vector feature extraction & masking)
  ;;   - nontrapping-fptoint (i32.trunc_sat_f32_s, i32.trunc_sat_f32_u)
  ;;   - branch-hinting      (@metadata.code.branch_hint "\01" / "\00")
  ;;
  ;; Memory layout (2 pages = 131,072 bytes):
  ;;   0x0000..0x00FF : 4x2 relaxed-SIMD weight banks (pos/neg i7 in [0..127])
  ;;                    Each head k in [0..3]:
  ;;                      W_pos[k] at 0x0000 + k*32 (16 bytes)
  ;;                      W_neg[k] at 0x0010 + k*32 (16 bytes)
  ;;   0x0100..0x01FF : 4 UA-family expected Akamai/TLS baseline vectors (16B ea)
  ;;                    0=Chrome, 1=Firefox, 2=Safari, 3=Generic/CLI
  ;;   0x0200..0x05FF : 4 GBDT decision trees (each 15 nodes x 16 bytes = 240B)
  ;;                    Node layout (16 bytes):
  ;;                      +0: i32 feat_idx (-1 = leaf)
  ;;                      +4: i32 threshold (or leaf_score if feat_idx == -1)
  ;;                      +8: i32 left_idx
  ;;                      +12: i32 right_idx
  ;;   0x1000..0x10FF : Active connection wire-format buffer (256 bytes):
  ;;                    TLS ClientHello + HTTP/2 SETTINGS/WINDOW/HEADERS payload
  ;;   0x1200..0x120F : Extracted 16-byte signed i8 feature vector
  ;;   0x1210..0x124F : Extracted 16 x i32 unquantized features (for GBDT)
  ;;   0x1400..0x143F : Action counters [ALLOW, MONITOR, CHALLENGE, BLOCK] + stats
  ;;   0x1500..0x15FF : Archetype x Action confusion matrix (6 x 4 x i32)
  ;; ==========================================================================

  (memory (export "memory") 2)

  ;; Memory region constants
  (global $W_BASE       i32 (i32.const 0))      ;; 0x0000 (128 bytes: 4 heads x (pos16, neg16))
  (global $BASE_PROF    i32 (i32.const 256))    ;; 0x0100 (64 bytes: 4 UA profiles x 16 bytes)
  (global $TREE_BASE    i32 (i32.const 512))    ;; 0x0200 (1024 bytes: 4 trees x 256 bytes)
  (global $WIRE_BUF     i32 (i32.const 4096))   ;; 0x1000
  (global $FEAT_I8      i32 (i32.const 4608))   ;; 0x1200
  (global $FEAT_I32     i32 (i32.const 4624))   ;; 0x1210
  (global $ACTION_CNT   i32 (i32.const 5120))   ;; 0x1400
  (global $CONFUSION    i32 (i32.const 5376))   ;; 0x1500

  ;; Linear model weights (4 specialist heads: TLS, H2-Akamai, Cross-Layer, Behavioral)
  ;; All weights strictly in [0..127] (positive and negative split) for bit-exact
  ;; i32x4.relaxed_dot_i8x16_i7x16_add_s across all CPUs and runtimes.
  (data (i32.const 0)
    ;; Head 0 (TLS / JA4 anomaly specialist): W_pos (16B) then W_neg (16B)
    "\34\2c\24\2e\38\0a\08\06\08\06\26\0c\22\08\0c\0a"
    "\02\04\06\02\04\02\02\04\02\02\04\02\04\02\04\02"
    ;; Head 1 (Akamai HTTP/2 SETTINGS & pseudo-header specialist): W_pos, W_neg
    "\08\0a\06\08\0c\3c\32\28\36\26\12\30\0a\0c\14\0a"
    "\02\02\02\02\04\02\04\04\02\04\02\02\02\02\04\02"
    ;; Head 2 (Cross-layer UA spoofing & JA4/H2 consistency): W_pos, W_neg
    "\1c\28\14\18\24\2a\18\16\24\16\3e\3c\26\10\24\12"
    "\04\02\04\02\02\04\02\02\04\02\02\02\04\04\02\02"
    ;; Head 3 (Behavioral cadence, header coherence & jitter): W_pos, W_neg
    "\0c\10\0c\0e\12\18\14\16\16\12\1e\1c\18\3c\34\32"
    "\02\02\02\04\02\02\04\02\02\04\02\02\02\02\04\04"
  )

  ;; Expected baseline feature profiles for 4 UA families (0=Chrome,1=Firefox,2=Safari,3=CLI)
  (data (i32.const 256)
    ;; Chrome baseline (TLS1.3, GREASE=1, 15 ciphers, 14 exts, H2 sig=1, m,a,s,p)
    "\00\00\04\04\02\00\02\02\00\02\00\00\00\06\04\06"
    ;; Firefox baseline (TLS1.3, GREASE=0, 14 ciphers, 12 exts, H2 sig=2, m,p,a,s)
    "\00\02\06\06\04\02\04\04\02\00\00\00\00\08\06\06"
    ;; Safari baseline (TLS1.3, GREASE=1, 13 ciphers, 11 exts, H2 sig=3, m,s,p,a)
    "\00\00\06\06\04\02\04\04\02\02\00\00\00\06\06\08"
    ;; CLI/Automation baseline (higher expected drift across TLS/H2)
    "\10\18\14\18\20\24\1c\18\20\14\18\1c\10\24\20\18"
  )

  ;; Deterministic PRNG state (reset on every benchmark() call)
  (global $rng_state (mut i64) (i64.const 0))

  ;; ==========================================================================
  ;; SplitMix64 PRNG & FNV-1a 64-bit checksum
  ;; ==========================================================================
  (func $next_u64 (result i64)
    (local $z i64)
    (global.set $rng_state
      (i64.add (global.get $rng_state) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $z (global.get $rng_state))
    (local.set $z
      (i64.mul
        (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30)))
        (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z
      (i64.mul
        (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27)))
        (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $next_u32 (param $bound i32) (result i32)
    (i32.rem_u (i32.wrap_i64 (call $next_u64)) (local.get $bound))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211))
  )

  ;; ==========================================================================
  ;; Helper to store a GBDT tree node (16 bytes)
  ;; ==========================================================================
  (func $set_node (param $tree i32) (param $idx i32) (param $feat i32) (param $thr i32) (param $l i32) (param $r i32)
    (local $ptr i32)
    (local.set $ptr
      (i32.add
        (i32.add (global.get $TREE_BASE) (i32.shl (local.get $tree) (i32.const 8)))
        (i32.shl (local.get $idx) (i32.const 4))))
    (i32.store offset=0  (local.get $ptr) (local.get $feat))
    (i32.store offset=4  (local.get $ptr) (local.get $thr))
    (i32.store offset=8  (local.get $ptr) (local.get $l))
    (i32.store offset=12 (local.get $ptr) (local.get $r))
  )

  ;; ==========================================================================
  ;; Populate 4 depth-3 GBDT scoring trees (Akamai H2 / TLS / Spoof / Behavior)
  ;; ==========================================================================
  (func $init_trees
    ;; Tree 0: Akamai H2 SETTINGS order + pseudo-header + WINDOW_UPDATE tree
    (call $set_node (i32.const 0) (i32.const 0) (i32.const 5)  (i32.const 32) (i32.const 1) (i32.const 2))
    (call $set_node (i32.const 0) (i32.const 1) (i32.const 8)  (i32.const 24) (i32.const 3) (i32.const 4))
    (call $set_node (i32.const 0) (i32.const 2) (i32.const 6)  (i32.const 36) (i32.const 5) (i32.const 6))
    (call $set_node (i32.const 0) (i32.const 3) (i32.const 7)  (i32.const 28) (i32.const 7) (i32.const 8))
    (call $set_node (i32.const 0) (i32.const 4) (i32.const 11) (i32.const 40) (i32.const 9) (i32.const 10))
    (call $set_node (i32.const 0) (i32.const 5) (i32.const 9)  (i32.const 25) (i32.const 11) (i32.const 12))
    (call $set_node (i32.const 0) (i32.const 6) (i32.const 11) (i32.const 45) (i32.const 13) (i32.const 14))
    ;; Leaves for Tree 0
    (call $set_node (i32.const 0) (i32.const 7)  (i32.const -1) (i32.const -42) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 0) (i32.const 8)  (i32.const -1) (i32.const  14) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 0) (i32.const 9)  (i32.const -1) (i32.const  28) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 0) (i32.const 10) (i32.const -1) (i32.const  78) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 0) (i32.const 11) (i32.const -1) (i32.const  46) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 0) (i32.const 12) (i32.const -1) (i32.const  92) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 0) (i32.const 13) (i32.const -1) (i32.const 105) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 0) (i32.const 14) (i32.const -1) (i32.const 148) (i32.const 0) (i32.const 0))

    ;; Tree 1: TLS ClientHello JA4 + GREASE + Cipher/Extension spoofing tree
    (call $set_node (i32.const 1) (i32.const 0) (i32.const 10) (i32.const 36) (i32.const 1) (i32.const 2))
    (call $set_node (i32.const 1) (i32.const 1) (i32.const 4)  (i32.const 30) (i32.const 3) (i32.const 4))
    (call $set_node (i32.const 1) (i32.const 2) (i32.const 0)  (i32.const 24) (i32.const 5) (i32.const 6))
    (call $set_node (i32.const 1) (i32.const 3) (i32.const 1)  (i32.const 20) (i32.const 7) (i32.const 8))
    (call $set_node (i32.const 1) (i32.const 4) (i32.const 3)  (i32.const 34) (i32.const 9) (i32.const 10))
    (call $set_node (i32.const 1) (i32.const 5) (i32.const 12) (i32.const 30) (i32.const 11) (i32.const 12))
    (call $set_node (i32.const 1) (i32.const 6) (i32.const 2)  (i32.const 40) (i32.const 13) (i32.const 14))
    ;; Leaves for Tree 1
    (call $set_node (i32.const 1) (i32.const 7)  (i32.const -1) (i32.const -38) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 1) (i32.const 8)  (i32.const -1) (i32.const  18) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 1) (i32.const 9)  (i32.const -1) (i32.const  34) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 1) (i32.const 10) (i32.const -1) (i32.const  82) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 1) (i32.const 11) (i32.const -1) (i32.const  62) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 1) (i32.const 12) (i32.const -1) (i32.const 108) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 1) (i32.const 13) (i32.const -1) (i32.const 116) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 1) (i32.const 14) (i32.const -1) (i32.const 156) (i32.const 0) (i32.const 0))

    ;; Tree 2: Behavioral burstiness, header coherence & headless browser detector
    (call $set_node (i32.const 2) (i32.const 0) (i32.const 13) (i32.const 42) (i32.const 1) (i32.const 2))
    (call $set_node (i32.const 2) (i32.const 1) (i32.const 14) (i32.const 35) (i32.const 3) (i32.const 4))
    (call $set_node (i32.const 2) (i32.const 2) (i32.const 15) (i32.const 38) (i32.const 5) (i32.const 6))
    (call $set_node (i32.const 2) (i32.const 3) (i32.const 15) (i32.const 25) (i32.const 7) (i32.const 8))
    (call $set_node (i32.const 2) (i32.const 4) (i32.const 10) (i32.const 28) (i32.const 9) (i32.const 10))
    (call $set_node (i32.const 2) (i32.const 5) (i32.const 14) (i32.const 45) (i32.const 11) (i32.const 12))
    (call $set_node (i32.const 2) (i32.const 6) (i32.const 5)  (i32.const 28) (i32.const 13) (i32.const 14))
    ;; Leaves for Tree 2
    (call $set_node (i32.const 2) (i32.const 7)  (i32.const -1) (i32.const -34) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 2) (i32.const 8)  (i32.const -1) (i32.const  12) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 2) (i32.const 9)  (i32.const -1) (i32.const  32) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 2) (i32.const 10) (i32.const -1) (i32.const  76) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 2) (i32.const 11) (i32.const -1) (i32.const  54) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 2) (i32.const 12) (i32.const -1) (i32.const  98) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 2) (i32.const 13) (i32.const -1) (i32.const  88) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 2) (i32.const 14) (i32.const -1) (i32.const 140) (i32.const 0) (i32.const 0))

    ;; Tree 3: Joint cross-layer spoofing (UA vs TLS vs H2 SETTINGS)
    (call $set_node (i32.const 3) (i32.const 0) (i32.const 11) (i32.const 30) (i32.const 1) (i32.const 2))
    (call $set_node (i32.const 3) (i32.const 1) (i32.const 10) (i32.const 32) (i32.const 3) (i32.const 4))
    (call $set_node (i32.const 3) (i32.const 2) (i32.const 10) (i32.const 40) (i32.const 5) (i32.const 6))
    (call $set_node (i32.const 3) (i32.const 3) (i32.const 12) (i32.const 26) (i32.const 7) (i32.const 8))
    (call $set_node (i32.const 3) (i32.const 4) (i32.const 8)  (i32.const 30) (i32.const 9) (i32.const 10))
    (call $set_node (i32.const 3) (i32.const 5) (i32.const 13) (i32.const 36) (i32.const 11) (i32.const 12))
    (call $set_node (i32.const 3) (i32.const 6) (i32.const 4)  (i32.const 36) (i32.const 13) (i32.const 14))
    ;; Leaves for Tree 3
    (call $set_node (i32.const 3) (i32.const 7)  (i32.const -1) (i32.const -30) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 3) (i32.const 8)  (i32.const -1) (i32.const  22) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 3) (i32.const 9)  (i32.const -1) (i32.const  44) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 3) (i32.const 10) (i32.const -1) (i32.const  86) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 3) (i32.const 11) (i32.const -1) (i32.const  66) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 3) (i32.const 12) (i32.const -1) (i32.const 112) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 3) (i32.const 13) (i32.const -1) (i32.const 118) (i32.const 0) (i32.const 0))
    (call $set_node (i32.const 3) (i32.const 14) (i32.const -1) (i32.const 162) (i32.const 0) (i32.const 0))
  )

  ;; ==========================================================================
  ;; Synthesize realistic wire-format TLS ClientHello + HTTP/2 connection
  ;; into $WIRE_BUF (0x1000..0x10FF) for archetype in [0..5]:
  ;;   0 = Chrome 128+ (human)
  ;;   1 = Firefox 130+ (human)
  ;;   2 = Safari 18 (human)
  ;;   3 = Headless Chromium / Playwright (stealth bot)
  ;;   4 = Go/Python/curl spoofed-UA scraper (bot)
  ;;   5 = Legacy TLS 1.2 / malformed H2 DDoS botnet (bot)
  ;;
  ;; Wire layout at $WIRE_BUF:
  ;;   +0  : u16 tls_version (0x0304=TLS1.3, 0x0303=TLS1.2)
  ;;   +2  : u8  claimed_ua_family (0=Chrome, 1=Firefox, 2=Safari, 3=CLI)
  ;;   +3  : u8  sni_alpn_flags (bit0=valid_sni, bit1=h2_alpn, bit2=raw_ip_sni)
  ;;   +4  : u8  num_ciphers (<=16)
  ;;   +5  : u8  num_exts (<=16)
  ;;   +6  : u8  num_h2_settings (<=6)
  ;;   +7  : u8  h2_priority_frames
  ;;   +8  : u32 h2_window_update
  ;;   +12 : u32 pseudo_order (4 ASCII chars packed: 'm','a','s','p' etc.)
  ;;   +16 : u16 req_per_sec_x10
  ;;   +18 : u16 rtt_jitter_us
  ;;   +20 : u8  header_count
  ;;   +21 : u8  sec_ch_ua_valid (0 or 1)
  ;;   +22 : u8  h2_enable_push_seen (0, 1, or 2=absent)
  ;;   +23 : u8  reserved
  ;;   +32..+63  : u16 cipher_suites[16]
  ;;   +64..+95  : u16 extensions[16]
  ;;   +96..+143 : H2 SETTINGS pairs (up to 6 x 8 bytes: u16 id, u16 pad, u32 val)
  ;; ==========================================================================
  (func $synth_connection (param $arch i32)
    (local $b i32) (local $k i32)
    (local $grease i32)
    (local $jitter i32)
    (local.set $b (global.get $WIRE_BUF))

    ;; Choose valid GREASE value (0x0a0a, 0x1a1a, ..., 0xfafa)
    (local.set $grease (i32.or (i32.shl (call $next_u32 (i32.const 16)) (i32.const 12)) (i32.const 0x0a0a)))
    (local.set $grease (i32.or (local.get $grease) (i32.shr_u (i32.and (local.get $grease) (i32.const 0xf000)) (i32.const 8))))

    ;; Archetype 0: Chrome 128+
    (if (i32.eq (local.get $arch) (i32.const 0))
      (then
        (i32.store16 offset=0 (local.get $b) (i32.const 0x0304))
        (i32.store8  offset=2 (local.get $b) (i32.const 0))
        (i32.store8  offset=3 (local.get $b) (i32.const 3)) ;; valid SNI + h2 ALPN
        (i32.store8  offset=4 (local.get $b) (i32.const 15))
        (i32.store8  offset=5 (local.get $b) (i32.const 14))
        (i32.store8  offset=6 (local.get $b) (i32.const 4))
        (i32.store8  offset=7 (local.get $b) (i32.const 1))
        (i32.store   offset=8 (local.get $b) (i32.const 15663105))
        (i32.store   offset=12 (local.get $b) (i32.const 0x7073616d)) ;; "masp"
        (i32.store16 offset=16 (local.get $b) (i32.add (i32.const 15) (call $next_u32 (i32.const 35))))
        (i32.store16 offset=18 (local.get $b) (i32.add (i32.const 1800) (call $next_u32 (i32.const 4500))))
        (i32.store8  offset=20 (local.get $b) (i32.add (i32.const 13) (call $next_u32 (i32.const 5))))
        (i32.store8  offset=21 (local.get $b) (i32.const 1))
        (i32.store8  offset=22 (local.get $b) (i32.const 0))
        ;; Cipher suites: GREASE + TLS 1.3 + standard ECDHE
        (i32.store16 offset=32 (local.get $b) (local.get $grease))
        (i32.store16 offset=34 (local.get $b) (i32.const 0x1301))
        (i32.store16 offset=36 (local.get $b) (i32.const 0x1302))
        (i32.store16 offset=38 (local.get $b) (i32.const 0x1303))
        (i32.store16 offset=40 (local.get $b) (i32.const 0xc02b))
        (i32.store16 offset=42 (local.get $b) (i32.const 0xc02f))
        (i32.store16 offset=44 (local.get $b) (i32.const 0xcca9))
        (i32.store16 offset=46 (local.get $b) (i32.const 0xcca8))
        (i32.store16 offset=48 (local.get $b) (i32.const 0xc02c))
        (i32.store16 offset=50 (local.get $b) (i32.const 0xc030))
        (i32.store16 offset=52 (local.get $b) (i32.const 0xc013))
        (i32.store16 offset=54 (local.get $b) (i32.const 0xc014))
        (i32.store16 offset=56 (local.get $b) (i32.const 0x009c))
        (i32.store16 offset=58 (local.get $b) (i32.const 0x009d))
        (i32.store16 offset=60 (local.get $b) (i32.const 0x002f))
        ;; Extensions (with GREASE at start and end)
        (i32.store16 offset=64 (local.get $b) (local.get $grease))
        (i32.store16 offset=66 (local.get $b) (i32.const 0))   ;; SNI
        (i32.store16 offset=68 (local.get $b) (i32.const 23))  ;; extended_master_secret
        (i32.store16 offset=70 (local.get $b) (i32.const 65281)) ;; renegotiation
        (i32.store16 offset=72 (local.get $b) (i32.const 10))  ;; supported_groups
        (i32.store16 offset=74 (local.get $b) (i32.const 11))  ;; ec_point_formats
        (i32.store16 offset=76 (local.get $b) (i32.const 35))  ;; session_ticket
        (i32.store16 offset=78 (local.get $b) (i32.const 16))  ;; ALPN
        (i32.store16 offset=80 (local.get $b) (i32.const 5))   ;; status_request
        (i32.store16 offset=82 (local.get $b) (i32.const 13))  ;; signature_algorithms
        (i32.store16 offset=84 (local.get $b) (i32.const 43))  ;; supported_versions
        (i32.store16 offset=86 (local.get $b) (i32.const 45))  ;; psk_key_exchange_modes
        (i32.store16 offset=88 (local.get $b) (i32.const 51))  ;; key_share
        (i32.store16 offset=90 (local.get $b) (local.get $grease))
        ;; Akamai H2 SETTINGS: 1:65536, 2:0, 4:6291456, 6:262144
        (i32.store16 offset=96  (local.get $b) (i32.const 1)) (i32.store offset=100 (local.get $b) (i32.const 65536))
        (i32.store16 offset=104 (local.get $b) (i32.const 2)) (i32.store offset=108 (local.get $b) (i32.const 0))
        (i32.store16 offset=112 (local.get $b) (i32.const 4)) (i32.store offset=116 (local.get $b) (i32.const 6291456))
        (i32.store16 offset=120 (local.get $b) (i32.const 6)) (i32.store offset=124 (local.get $b) (i32.const 262144))
        (return)
      )
    )

    ;; Archetype 1: Firefox 130+
    (if (i32.eq (local.get $arch) (i32.const 1))
      (then
        (i32.store16 offset=0 (local.get $b) (i32.const 0x0304))
        (i32.store8  offset=2 (local.get $b) (i32.const 1))
        (i32.store8  offset=3 (local.get $b) (i32.const 3))
        (i32.store8  offset=4 (local.get $b) (i32.const 14))
        (i32.store8  offset=5 (local.get $b) (i32.const 12))
        (i32.store8  offset=6 (local.get $b) (i32.const 3))
        (i32.store8  offset=7 (local.get $b) (i32.const 5))
        (i32.store   offset=8 (local.get $b) (i32.const 12517377))
        (i32.store   offset=12 (local.get $b) (i32.const 0x7361706d)) ;; "mpas"
        (i32.store16 offset=16 (local.get $b) (i32.add (i32.const 12) (call $next_u32 (i32.const 30))))
        (i32.store16 offset=18 (local.get $b) (i32.add (i32.const 2000) (call $next_u32 (i32.const 4000))))
        (i32.store8  offset=20 (local.get $b) (i32.add (i32.const 11) (call $next_u32 (i32.const 4))))
        (i32.store8  offset=21 (local.get $b) (i32.const 1))
        (i32.store8  offset=22 (local.get $b) (i32.const 2))
        ;; Firefox ciphers: no GREASE, 0x1301, 0x1303, 0x1302 ...
        (i32.store16 offset=32 (local.get $b) (i32.const 0x1301))
        (i32.store16 offset=34 (local.get $b) (i32.const 0x1303))
        (i32.store16 offset=36 (local.get $b) (i32.const 0x1302))
        (i32.store16 offset=38 (local.get $b) (i32.const 0xc02b))
        (i32.store16 offset=40 (local.get $b) (i32.const 0xc02f))
        (i32.store16 offset=42 (local.get $b) (i32.const 0xcca9))
        (i32.store16 offset=44 (local.get $b) (i32.const 0xcca8))
        (i32.store16 offset=46 (local.get $b) (i32.const 0xc02c))
        (i32.store16 offset=48 (local.get $b) (i32.const 0xc030))
        (i32.store16 offset=50 (local.get $b) (i32.const 0xc00a))
        (i32.store16 offset=52 (local.get $b) (i32.const 0xc009))
        (i32.store16 offset=54 (local.get $b) (i32.const 0xc013))
        (i32.store16 offset=56 (local.get $b) (i32.const 0xc014))
        (i32.store16 offset=58 (local.get $b) (i32.const 0x009c))
        ;; Extensions (no GREASE)
        (i32.store16 offset=64 (local.get $b) (i32.const 0))
        (i32.store16 offset=66 (local.get $b) (i32.const 23))
        (i32.store16 offset=68 (local.get $b) (i32.const 65281))
        (i32.store16 offset=70 (local.get $b) (i32.const 10))
        (i32.store16 offset=72 (local.get $b) (i32.const 11))
        (i32.store16 offset=74 (local.get $b) (i32.const 35))
        (i32.store16 offset=76 (local.get $b) (i32.const 16))
        (i32.store16 offset=78 (local.get $b) (i32.const 5))
        (i32.store16 offset=80 (local.get $b) (i32.const 51))
        (i32.store16 offset=82 (local.get $b) (i32.const 43))
        (i32.store16 offset=84 (local.get $b) (i32.const 13))
        (i32.store16 offset=86 (local.get $b) (i32.const 45))
        ;; Akamai H2 SETTINGS: 1:65536, 4:131072, 5:16384
        (i32.store16 offset=96  (local.get $b) (i32.const 1)) (i32.store offset=100 (local.get $b) (i32.const 65536))
        (i32.store16 offset=104 (local.get $b) (i32.const 4)) (i32.store offset=108 (local.get $b) (i32.const 131072))
        (i32.store16 offset=112 (local.get $b) (i32.const 5)) (i32.store offset=116 (local.get $b) (i32.const 16384))
        (return)
      )
    )

    ;; Archetype 2: Safari 18
    (if (i32.eq (local.get $arch) (i32.const 2))
      (then
        (i32.store16 offset=0 (local.get $b) (i32.const 0x0304))
        (i32.store8  offset=2 (local.get $b) (i32.const 2))
        (i32.store8  offset=3 (local.get $b) (i32.const 3))
        (i32.store8  offset=4 (local.get $b) (i32.const 13))
        (i32.store8  offset=5 (local.get $b) (i32.const 11))
        (i32.store8  offset=6 (local.get $b) (i32.const 3))
        (i32.store8  offset=7 (local.get $b) (i32.const 0))
        (i32.store   offset=8 (local.get $b) (i32.const 10485760))
        (i32.store   offset=12 (local.get $b) (i32.const 0x6170736d)) ;; "mspa"
        (i32.store16 offset=16 (local.get $b) (i32.add (i32.const 10) (call $next_u32 (i32.const 28))))
        (i32.store16 offset=18 (local.get $b) (i32.add (i32.const 1600) (call $next_u32 (i32.const 3800))))
        (i32.store8  offset=20 (local.get $b) (i32.add (i32.const 10) (call $next_u32 (i32.const 4))))
        (i32.store8  offset=21 (local.get $b) (i32.const 1))
        (i32.store8  offset=22 (local.get $b) (i32.const 0))
        ;; Safari ciphers (GREASE + TLS 1.3 + ECDHE)
        (i32.store16 offset=32 (local.get $b) (local.get $grease))
        (i32.store16 offset=34 (local.get $b) (i32.const 0x1301))
        (i32.store16 offset=36 (local.get $b) (i32.const 0x1302))
        (i32.store16 offset=38 (local.get $b) (i32.const 0x1303))
        (i32.store16 offset=40 (local.get $b) (i32.const 0xc02c))
        (i32.store16 offset=42 (local.get $b) (i32.const 0xc02b))
        (i32.store16 offset=44 (local.get $b) (i32.const 0xcca9))
        (i32.store16 offset=46 (local.get $b) (i32.const 0xc030))
        (i32.store16 offset=48 (local.get $b) (i32.const 0xc02f))
        (i32.store16 offset=50 (local.get $b) (i32.const 0xcca8))
        (i32.store16 offset=52 (local.get $b) (i32.const 0xc00a))
        (i32.store16 offset=54 (local.get $b) (i32.const 0xc009))
        (i32.store16 offset=56 (local.get $b) (i32.const 0xc014))
        ;; Extensions
        (i32.store16 offset=64 (local.get $b) (local.get $grease))
        (i32.store16 offset=66 (local.get $b) (i32.const 0))
        (i32.store16 offset=68 (local.get $b) (i32.const 23))
        (i32.store16 offset=70 (local.get $b) (i32.const 65281))
        (i32.store16 offset=72 (local.get $b) (i32.const 10))
        (i32.store16 offset=74 (local.get $b) (i32.const 11))
        (i32.store16 offset=76 (local.get $b) (i32.const 16))
        (i32.store16 offset=78 (local.get $b) (i32.const 5))
        (i32.store16 offset=80 (local.get $b) (i32.const 13))
        (i32.store16 offset=82 (local.get $b) (i32.const 43))
        (i32.store16 offset=84 (local.get $b) (i32.const 51))
        ;; Akamai H2 SETTINGS: 2:0, 4:2097152, 3:100
        (i32.store16 offset=96  (local.get $b) (i32.const 2)) (i32.store offset=100 (local.get $b) (i32.const 0))
        (i32.store16 offset=104 (local.get $b) (i32.const 4)) (i32.store offset=108 (local.get $b) (i32.const 2097152))
        (i32.store16 offset=112 (local.get $b) (i32.const 3)) (i32.store offset=116 (local.get $b) (i32.const 100))
        (return)
      )
    )

    ;; Archetype 3: Headless Chromium / Playwright (stealth automation)
    (if (i32.eq (local.get $arch) (i32.const 3))
      (then
        (i32.store16 offset=0 (local.get $b) (i32.const 0x0304))
        (i32.store8  offset=2 (local.get $b) (i32.const 0)) ;; claims Chrome
        (i32.store8  offset=3 (local.get $b) (i32.const 3))
        (i32.store8  offset=4 (local.get $b) (i32.const 15))
        (i32.store8  offset=5 (local.get $b) (i32.const 12)) ;; slightly fewer exts
        (i32.store8  offset=6 (local.get $b) (i32.const 4))
        (i32.store8  offset=7 (local.get $b) (i32.const 0)) ;; missing priority
        (i32.store   offset=8 (local.get $b) (i32.const 15663105))
        (i32.store   offset=12 (local.get $b) (i32.const 0x7073616d)) ;; "masp"
        (i32.store16 offset=16 (local.get $b) (i32.add (i32.const 160) (call $next_u32 (i32.const 240)))) ;; high RPS
        (i32.store16 offset=18 (local.get $b) (i32.add (i32.const 40) (call $next_u32 (i32.const 120)))) ;; robotic ultra-low jitter
        (i32.store8  offset=20 (local.get $b) (i32.const 7))  ;; missing sec-fetch/accept-lang headers
        (i32.store8  offset=21 (local.get $b) (i32.const 0))  ;; HeadlessChrome sec-ch-ua mismatch
        (i32.store8  offset=22 (local.get $b) (i32.const 0))
        (i32.store16 offset=32 (local.get $b) (local.get $grease))
        (i32.store16 offset=34 (local.get $b) (i32.const 0x1301))
        (i32.store16 offset=36 (local.get $b) (i32.const 0x1302))
        (i32.store16 offset=38 (local.get $b) (i32.const 0x1303))
        (local.set $k (i32.const 4))
        (loop $c3
          (i32.store16 (i32.add (i32.add (local.get $b) (i32.const 32)) (i32.shl (local.get $k) (i32.const 1)))
            (i32.add (i32.const 0xc020) (local.get $k)))
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (i32.lt_u (local.get $k) (i32.const 15))
          (@metadata.code.branch_hint "\01")
          (br_if $c3)
        )
        (i32.store16 offset=64 (local.get $b) (local.get $grease))
        (i32.store16 offset=66 (local.get $b) (i32.const 0))
        (i32.store16 offset=68 (local.get $b) (i32.const 10))
        (i32.store16 offset=70 (local.get $b) (i32.const 11))
        (i32.store16 offset=72 (local.get $b) (i32.const 16))
        (i32.store16 offset=74 (local.get $b) (i32.const 13))
        (i32.store16 offset=76 (local.get $b) (i32.const 43))
        (i32.store16 offset=78 (local.get $b) (i32.const 45))
        (i32.store16 offset=80 (local.get $b) (i32.const 51))
        (i32.store16 offset=82 (local.get $b) (i32.const 23))
        (i32.store16 offset=84 (local.get $b) (i32.const 35))
        (i32.store16 offset=86 (local.get $b) (local.get $grease))
        ;; H2 SETTINGS: Chrome-like IDs but slightly altered window / table
        (i32.store16 offset=96  (local.get $b) (i32.const 1)) (i32.store offset=100 (local.get $b) (i32.const 65536))
        (i32.store16 offset=104 (local.get $b) (i32.const 2)) (i32.store offset=108 (local.get $b) (i32.const 0))
        (i32.store16 offset=112 (local.get $b) (i32.const 4)) (i32.store offset=116 (local.get $b) (i32.const 6291456))
        (i32.store16 offset=120 (local.get $b) (i32.const 6)) (i32.store offset=124 (local.get $b) (i32.const 262144))
        (return)
      )
    )

    ;; Archetype 4: Go net/http or Python httpx spoofing Chrome/Safari User-Agent
    (if (i32.eq (local.get $arch) (i32.const 4))
      (then
        (i32.store16 offset=0 (local.get $b) (i32.const 0x0304))
        (i32.store8  offset=2 (local.get $b) (call $next_u32 (i32.const 3))) ;; spoofs browser UA!
        (i32.store8  offset=3 (local.get $b) (i32.const 3))
        (i32.store8  offset=4 (local.get $b) (i32.const 8))   ;; Go stdlib small cipher set
        (i32.store8  offset=5 (local.get $b) (i32.const 7))   ;; no GREASE
        (i32.store8  offset=6 (local.get $b) (i32.const 4))
        (i32.store8  offset=7 (local.get $b) (i32.const 0))
        (i32.store   offset=8 (local.get $b) (i32.const 1073741824)) ;; Go 1GiB window update!
        (i32.store   offset=12 (local.get $b) (i32.const 0x73706d61)) ;; "amps" anomalous order!
        (i32.store16 offset=16 (local.get $b) (i32.add (i32.const 220) (call $next_u32 (i32.const 300))))
        (i32.store16 offset=18 (local.get $b) (i32.add (i32.const 20) (call $next_u32 (i32.const 90))))
        (i32.store8  offset=20 (local.get $b) (i32.const 5))
        (i32.store8  offset=21 (local.get $b) (i32.const 0))
        (i32.store8  offset=22 (local.get $b) (i32.const 1)) ;; ENABLE_PUSH=1!
        ;; Go ciphers (no GREASE)
        (i32.store16 offset=32 (local.get $b) (i32.const 0x1301))
        (i32.store16 offset=34 (local.get $b) (i32.const 0x1302))
        (i32.store16 offset=36 (local.get $b) (i32.const 0x1303))
        (i32.store16 offset=38 (local.get $b) (i32.const 0xc02f))
        (i32.store16 offset=40 (local.get $b) (i32.const 0xc02b))
        (i32.store16 offset=42 (local.get $b) (i32.const 0xc030))
        (i32.store16 offset=44 (local.get $b) (i32.const 0xc02c))
        (i32.store16 offset=46 (local.get $b) (i32.const 0xcca8))
        ;; Go extensions
        (i32.store16 offset=64 (local.get $b) (i32.const 0))
        (i32.store16 offset=66 (local.get $b) (i32.const 5))
        (i32.store16 offset=68 (local.get $b) (i32.const 10))
        (i32.store16 offset=70 (local.get $b) (i32.const 11))
        (i32.store16 offset=72 (local.get $b) (i32.const 13))
        (i32.store16 offset=74 (local.get $b) (i32.const 43))
        (i32.store16 offset=76 (local.get $b) (i32.const 51))
        ;; Go net/http H2 SETTINGS order: 2:0, 4:4194304, 6:10485760, 5:16384
        (i32.store16 offset=96  (local.get $b) (i32.const 2)) (i32.store offset=100 (local.get $b) (i32.const 0))
        (i32.store16 offset=104 (local.get $b) (i32.const 4)) (i32.store offset=108 (local.get $b) (i32.const 4194304))
        (i32.store16 offset=112 (local.get $b) (i32.const 6)) (i32.store offset=116 (local.get $b) (i32.const 10485760))
        (i32.store16 offset=120 (local.get $b) (i32.const 5)) (i32.store offset=124 (local.get $b) (i32.const 16384))
        (return)
      )
    )

    ;; Archetype 5: Malicious legacy TLS 1.2 / malformed H2 botnet
    (i32.store16 offset=0 (local.get $b) (i32.const 0x0303)) ;; TLS 1.2 downgrade!
    (i32.store8  offset=2 (local.get $b) (i32.const 0))      ;; spoofs Chrome
    (i32.store8  offset=3 (local.get $b) (i32.const 4))      ;; raw-IP SNI, no h2 ALPN!
    (i32.store8  offset=4 (local.get $b) (i32.const 5))
    (i32.store8  offset=5 (local.get $b) (i32.const 4))
    (i32.store8  offset=6 (local.get $b) (i32.const 5))      ;; duplicate/malformed SETTINGS
    (i32.store8  offset=7 (local.get $b) (i32.const 0))
    (i32.store   offset=8 (local.get $b) (i32.const 0))      ;; zero window update
    (i32.store   offset=12 (local.get $b) (i32.const 0x6d706173)) ;; "sapm"
    (i32.store16 offset=16 (local.get $b) (i32.add (i32.const 480) (call $next_u32 (i32.const 450))))
    (local.set $jitter (call $next_u32 (i32.const 35)))
    (i32.store16 offset=18 (local.get $b) (local.get $jitter))
    (i32.store8  offset=20 (local.get $b) (i32.const 3))
    (i32.store8  offset=21 (local.get $b) (i32.const 0))
    (i32.store8  offset=22 (local.get $b) (i32.const 1))
    ;; Weak/legacy ciphers
    (i32.store16 offset=32 (local.get $b) (i32.const 0x002f))
    (i32.store16 offset=34 (local.get $b) (i32.const 0x0035))
    (i32.store16 offset=36 (local.get $b) (i32.const 0x000a))
    (i32.store16 offset=38 (local.get $b) (i32.const 0xc013))
    (i32.store16 offset=40 (local.get $b) (i32.const 0xc014))
    ;; Minimal extensions (missing supported_versions/key_share)
    (i32.store16 offset=64 (local.get $b) (i32.const 10))
    (i32.store16 offset=66 (local.get $b) (i32.const 11))
    (i32.store16 offset=68 (local.get $b) (i32.const 13))
    (i32.store16 offset=70 (local.get $b) (i32.const 35))
    ;; Malformed/out-of-order H2 SETTINGS with duplicate ID=4
    (i32.store16 offset=96  (local.get $b) (i32.const 6)) (i32.store offset=100 (local.get $b) (i32.const 65536))
    (i32.store16 offset=104 (local.get $b) (i32.const 4)) (i32.store offset=108 (local.get $b) (i32.const 65535))
    (i32.store16 offset=112 (local.get $b) (i32.const 4)) (i32.store offset=116 (local.get $b) (i32.const 131072))
    (i32.store16 offset=120 (local.get $b) (i32.const 2)) (i32.store offset=124 (local.get $b) (i32.const 1))
    (i32.store16 offset=128 (local.get $b) (i32.const 9)) (i32.store offset=132 (local.get $b) (i32.const 999))
  )

  ;; ==========================================================================
  ;; Check if 16-bit TLS codepoint is a RFC 8701 GREASE value ((x & 0x0f0f)==0x0a0a
  ;; and high nibble == low nibble)
  ;; ==========================================================================
  (func $is_grease (param $v i32) (result i32)
    (i32.and
      (i32.eq (i32.and (local.get $v) (i32.const 0x0f0f)) (i32.const 0x0a0a))
      (i32.eq (i32.shr_u (local.get $v) (i32.const 8)) (i32.and (local.get $v) (i32.const 0xff))))
  )

  ;; ==========================================================================
  ;; Parse wire buffer -> extract 16 features into $FEAT_I32 (i32[16]) and
  ;; quantized $FEAT_I8 (i8[16]), returning JA4+Akamai fingerprint hash (u32).
  ;; Exercises:
  ;;   - nontrapping-fptoint (i32.trunc_sat_f32_s / i32.trunc_sat_f32_u)
  ;;   - relaxed-simd (i8x16.relaxed_laneselect for UA-conditioned baselines)
  ;;   - branch-hinting
  ;; ==========================================================================
  (func $extract_features (result i32)
    (local $b i32)
    (local $tls_ver i32) (local $ua i32) (local $sni_alpn i32)
    (local $nc i32) (local $ne i32) (local $ns i32) (local $prio i32)
    (local $win_upd i32) (local $pseudo i32)
    (local $rps i32) (local $jitter i32) (local $hdr_cnt i32)
    (local $sec_ch i32) (local $push_seen i32)
    (local $k i32) (local $val i32) (local $id i32) (local $sval i32)
    (local $grease_c i32) (local $grease_e i32)
    (local $tls13_ciphers i32) (local $modern_exts i32)
    (local $ja4_hash i32)
    (local $h2_order_sig i32) (local $h2_dup_or_unk i32) (local $seen_mask i32)
    (local $init_win i32) (local $hdr_tbl i32)
    (local $f0 i32) (local $f1 i32) (local $f2 i32) (local $f3 i32)
    (local $f4 i32) (local $f5 i32) (local $f6 i32) (local $f7 i32)
    (local $f8 i32) (local $f9 i32) (local $f10 i32) (local $f11 i32)
    (local $f12 i32) (local $f13 i32) (local $f14 i32) (local $f15 i32)
    (local $ratio f32)
    (local $raw_vec v128) (local $base_vec v128) (local $ua_mask v128) (local $adj_vec v128)

    (local.set $b (global.get $WIRE_BUF))
    (local.set $tls_ver   (i32.load16_u offset=0 (local.get $b)))
    (local.set $ua        (i32.load8_u  offset=2 (local.get $b)))
    (local.set $sni_alpn  (i32.load8_u  offset=3 (local.get $b)))
    (local.set $nc        (i32.load8_u  offset=4 (local.get $b)))
    (local.set $ne        (i32.load8_u  offset=5 (local.get $b)))
    (local.set $ns        (i32.load8_u  offset=6 (local.get $b)))
    (local.set $prio      (i32.load8_u  offset=7 (local.get $b)))
    (local.set $win_upd   (i32.load     offset=8 (local.get $b)))
    (local.set $pseudo    (i32.load     offset=12 (local.get $b)))
    (local.set $rps       (i32.load16_u offset=16 (local.get $b)))
    (local.set $jitter    (i32.load16_u offset=18 (local.get $b)))
    (local.set $hdr_cnt   (i32.load8_u  offset=20 (local.get $b)))
    (local.set $sec_ch    (i32.load8_u  offset=21 (local.get $b)))
    (local.set $push_seen (i32.load8_u  offset=22 (local.get $b)))

    ;; --- 1. Parse TLS Cipher Suites & compute GREASE-stripped JA4 cipher hash ---
    (local.set $ja4_hash (i32.const 2166136261))
    (local.set $grease_c (i32.const 0))
    (local.set $tls13_ciphers (i32.const 0))
    (local.set $k (i32.const 0))
    (loop $cipher_loop
      (local.set $val (i32.load16_u (i32.add (i32.add (local.get $b) (i32.const 32)) (i32.shl (local.get $k) (i32.const 1)))))
      (call $is_grease (local.get $val))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $grease_c (i32.add (local.get $grease_c) (i32.const 1)))
        )
        (else
          ;; Count TLS 1.3 AEAD suites (0x1301..0x1305)
          (if (i32.eq (i32.and (local.get $val) (i32.const 0xff00)) (i32.const 0x1300))
            (then (local.set $tls13_ciphers (i32.add (local.get $tls13_ciphers) (i32.const 1)))))
          (local.set $ja4_hash (i32.mul (i32.xor (local.get $ja4_hash) (local.get $val)) (i32.const 16777619)))
        )
      )
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (i32.lt_u (local.get $k) (local.get $nc))
      (@metadata.code.branch_hint "\01")
      (br_if $cipher_loop)
    )

    ;; --- 2. Parse TLS Extensions & check modern TLS 1.3 extensions ---
    (local.set $grease_e (i32.const 0))
    (local.set $modern_exts (i32.const 0))
    (local.set $k (i32.const 0))
    (loop $ext_loop
      (local.set $val (i32.load16_u (i32.add (i32.add (local.get $b) (i32.const 64)) (i32.shl (local.get $k) (i32.const 1)))))
      (call $is_grease (local.get $val))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $grease_e (i32.add (local.get $grease_e) (i32.const 1)))
        )
        (else
          ;; Check key modern extensions: ALPN(16), supported_versions(43), psk(45), key_share(51), SNI(0)
          (if (i32.or
                (i32.or (i32.eq (local.get $val) (i32.const 16)) (i32.eq (local.get $val) (i32.const 43)))
                (i32.or (i32.eq (local.get $val) (i32.const 45)) (i32.eq (local.get $val) (i32.const 51))))
            (then (local.set $modern_exts (i32.add (local.get $modern_exts) (i32.const 1)))))
          (local.set $ja4_hash (i32.mul (i32.xor (local.get $ja4_hash) (local.get $val)) (i32.const 16777619)))
        )
      )
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (i32.lt_u (local.get $k) (local.get $ne))
      (@metadata.code.branch_hint "\01")
      (br_if $ext_loop)
    )

    ;; --- 3. Parse Akamai HTTP/2 SETTINGS frame sequence in exact wire order ---
    (local.set $h2_order_sig (i32.const 0))
    (local.set $h2_dup_or_unk (i32.const 0))
    (local.set $seen_mask (i32.const 0))
    (local.set $init_win (i32.const 65535))
    (local.set $hdr_tbl (i32.const 4096))
    (local.set $k (i32.const 0))
    (loop $h2_loop
      (local.set $id (i32.load16_u (i32.add (i32.add (local.get $b) (i32.const 96)) (i32.shl (local.get $k) (i32.const 3)))))
      (local.set $sval (i32.load (i32.add (i32.add (local.get $b) (i32.const 100)) (i32.shl (local.get $k) (i32.const 3)))))
      ;; Encode exact order signature (base-16 nibble stream: e.g. Chrome 1,2,4,6 -> 0x1246)
      (local.set $h2_order_sig (i32.or (i32.shl (local.get $h2_order_sig) (i32.const 4)) (i32.and (local.get $id) (i32.const 15))))

      ;; Unknown setting ID (> 6 or == 0) or duplicate setting ID (rare anomaly)
      (i32.or (i32.eqz (local.get $id)) (i32.gt_u (local.get $id) (i32.const 6)))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $h2_dup_or_unk (i32.add (local.get $h2_dup_or_unk) (i32.const 1)))
        )
        (else
          (if (i32.and (local.get $seen_mask) (i32.shl (i32.const 1) (local.get $id)))
            (then (local.set $h2_dup_or_unk (i32.add (local.get $h2_dup_or_unk) (i32.const 1)))))
          (local.set $seen_mask (i32.or (local.get $seen_mask) (i32.shl (i32.const 1) (local.get $id))))
          (if (i32.eq (local.get $id) (i32.const 1)) (then (local.set $hdr_tbl (local.get $sval))))
          (if (i32.eq (local.get $id) (i32.const 4)) (then (local.set $init_win (local.get $sval))))
        )
      )
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (i32.lt_u (local.get $k) (local.get $ns))
      (@metadata.code.branch_hint "\01")
      (br_if $h2_loop)
    )

    ;; Mix Akamai H2 order signature into connection fingerprint hash
    (local.set $ja4_hash (i32.mul (i32.xor (local.get $ja4_hash) (local.get $h2_order_sig)) (i32.const 16777619)))
    (local.set $ja4_hash (i32.mul (i32.xor (local.get $ja4_hash) (local.get $pseudo)) (i32.const 16777619)))

    ;; --- 4. Compute 16 normalized behavioral & fingerprint features [0..100] ---
    ;; f0: TLS version & TLS 1.3 cipher downgrade anomaly
    (local.set $f0
      (i32.add
        (select (i32.const 0) (i32.const 55) (i32.eq (local.get $tls_ver) (i32.const 0x0304)))
        (select (i32.const 0) (i32.const 35) (i32.ge_u (local.get $tls13_ciphers) (i32.const 3)))))

    ;; f1: GREASE consistency with claimed UA (Chrome/Safari expect GREASE; Firefox expects 0)
    (if (i32.or (i32.eq (local.get $ua) (i32.const 0)) (i32.eq (local.get $ua) (i32.const 2)))
      (then
        (local.set $f1 (select (i32.const 4) (i32.const 72) (i32.gt_u (i32.add (local.get $grease_c) (local.get $grease_e)) (i32.const 0))))
      )
      (else
        (local.set $f1 (select (i32.const 6) (i32.const 52) (i32.eqz (i32.add (local.get $grease_c) (local.get $grease_e)))))
      )
    )

    ;; f2: Cipher suite count deviation via floating-point ratio + i32.trunc_sat_f32_u
    (local.set $ratio
      (f32.mul
        (f32.abs (f32.sub (f32.convert_i32_u (local.get $nc)) (f32.const 14.0)))
        (f32.const 8.5)))
    (local.set $f2 (i32.trunc_sat_f32_u (f32.min (local.get $ratio) (f32.const 100.0))))

    ;; f3: Modern TLS extension completeness anomaly
    (local.set $f3
      (i32.mul (i32.sub (i32.const 4) (local.get $modern_exts)) (i32.const 24)))

    ;; f4: Cipher-to-extension density anomaly via f32 + trunc_sat_f32_s
    (local.set $ratio
      (f32.mul
        (f32.abs
          (f32.sub
            (f32.div (f32.convert_i32_u (local.get $nc)) (f32.max (f32.convert_i32_u (local.get $ne)) (f32.const 1.0)))
            (f32.const 1.12)))
        (f32.const 95.0)))
    (local.set $f4
      (i32.add
        (i32.trunc_sat_f32_s (f32.min (local.get $ratio) (f32.const 85.0)))
        (select (i32.const 0) (i32.const 25) (i32.ge_u (local.get $ne) (i32.const 10)))))

    ;; f5: Akamai H2 SETTINGS exact order deviation from claimed browser
    ;; Expected: Chrome=0x1246, Firefox=0x145, Safari=0x243
    (local.set $f5 (i32.const 78))
    (if (i32.and (i32.eq (local.get $ua) (i32.const 0)) (i32.eq (local.get $h2_order_sig) (i32.const 0x1246)))
      (then (local.set $f5 (i32.const 4))))
    (if (i32.and (i32.eq (local.get $ua) (i32.const 1)) (i32.eq (local.get $h2_order_sig) (i32.const 0x145)))
      (then (local.set $f5 (i32.const 4))))
    (if (i32.and (i32.eq (local.get $ua) (i32.const 2)) (i32.eq (local.get $h2_order_sig) (i32.const 0x243)))
      (then (local.set $f5 (i32.const 4))))
    (local.set $f5 (i32.add (local.get $f5) (i32.mul (local.get $h2_dup_or_unk) (i32.const 22))))

    ;; f6: H2 SETTINGS parameter value anomaly (INITIAL_WINDOW_SIZE / HEADER_TABLE_SIZE)
    (local.set $f6 (i32.const 8))
    (if (i32.or (i32.eq (local.get $init_win) (i32.const 65535)) (i32.eq (local.get $init_win) (i32.const 4194304)))
      (then (local.set $f6 (i32.const 64))))
    (if (i32.gt_u (local.get $h2_dup_or_unk) (i32.const 0))
      (then (local.set $f6 (i32.add (local.get $f6) (i32.const 32)))))

    ;; f7: WINDOW_UPDATE ratio anomaly via f32 division + i32.trunc_sat_f32_u
    (local.set $ratio
      (f32.div
        (f32.convert_i32_u (local.get $win_upd))
        (f32.max (f32.convert_i32_u (local.get $init_win)) (f32.const 1.0))))
    (if (i32.eqz (local.get $win_upd))
      (then (local.set $f7 (i32.const 92)))
      (else
        (if (f32.gt (local.get $ratio) (f32.const 120.0))
          (then (local.set $f7 (i32.const 86)))
          (else
            (local.set $f7
              (i32.trunc_sat_f32_u
                (f32.min
                  (f32.mul (f32.abs (f32.sub (local.get $ratio) (f32.const 3.2))) (f32.const 2.5))
                  (f32.const 60.0))))
          )
        )
      )
    )

    ;; f8: HTTP/2 pseudo-header order mismatch against claimed UA
    (local.set $f8 (i32.const 84))
    (if (i32.and (i32.eq (local.get $ua) (i32.const 0)) (i32.eq (local.get $pseudo) (i32.const 0x7073616d)))
      (then (local.set $f8 (i32.const 2))))
    (if (i32.and (i32.eq (local.get $ua) (i32.const 1)) (i32.eq (local.get $pseudo) (i32.const 0x7361706d)))
      (then (local.set $f8 (i32.const 2))))
    (if (i32.and (i32.eq (local.get $ua) (i32.const 2)) (i32.eq (local.get $pseudo) (i32.const 0x6170736d)))
      (then (local.set $f8 (i32.const 2))))

    ;; f9: PRIORITY frame & ENABLE_PUSH anomaly
    (local.set $f9
      (i32.add
        (select (i32.const 54) (i32.const 4) (i32.eq (local.get $push_seen) (i32.const 1)))
        (select (i32.const 28) (i32.const 4)
          (i32.and (i32.eq (local.get $ua) (i32.const 1)) (i32.eqz (local.get $prio))))))

    ;; f10: Cross-layer UA-to-TLS spoofing composite
    (local.set $f10
      (i32.shr_u (i32.add (i32.add (local.get $f0) (local.get $f1)) (i32.add (local.get $f2) (local.get $f3))) (i32.const 2)))

    ;; f11: Cross-layer UA-to-H2 spoofing composite
    (local.set $f11
      (i32.shr_u (i32.add (i32.add (local.get $f5) (local.get $f6)) (i32.add (local.get $f7) (local.get $f8))) (i32.const 2)))

    ;; f12: SNI & ALPN negotiation anomaly
    (local.set $f12
      (i32.add
        (select (i32.const 0) (i32.const 45) (i32.and (local.get $sni_alpn) (i32.const 1)))
        (i32.add
          (select (i32.const 0) (i32.const 35) (i32.and (local.get $sni_alpn) (i32.const 2)))
          (select (i32.const 20) (i32.const 0) (i32.and (local.get $sni_alpn) (i32.const 4))))))

    ;; f13: Request cadence burstiness (rps_x10 / 5.5 clamped to [0..100])
    (local.set $f13
      (i32.trunc_sat_f32_u
        (f32.min (f32.div (f32.convert_i32_u (local.get $rps)) (f32.const 5.5)) (f32.const 100.0))))

    ;; f14: Header completeness & sec-ch-ua consistency
    (local.set $f14
      (i32.add
        (select (i32.const 4) (i32.const 56) (local.get $sec_ch))
        (i32.trunc_sat_f32_u
          (f32.min
            (f32.mul (f32.max (f32.sub (f32.const 12.0) (f32.convert_i32_u (local.get $hdr_cnt))) (f32.const 0.0)) (f32.const 6.0))
            (f32.const 44.0)))))

    ;; f15: Robotic low-jitter RTT anomaly (human jitter ~1500-6000us, bot < 200us)
    (local.set $f15
      (i32.trunc_sat_f32_u
        (f32.min
          (f32.div (f32.const 9500.0) (f32.add (f32.convert_i32_u (local.get $jitter)) (f32.const 80.0)))
          (f32.const 100.0))))

    ;; Store unquantized i32[16] features for GBDT tree traversal
    (i32.store offset=0  (global.get $FEAT_I32) (local.get $f0))
    (i32.store offset=4  (global.get $FEAT_I32) (local.get $f1))
    (i32.store offset=8  (global.get $FEAT_I32) (local.get $f2))
    (i32.store offset=12 (global.get $FEAT_I32) (local.get $f3))
    (i32.store offset=16 (global.get $FEAT_I32) (local.get $f4))
    (i32.store offset=20 (global.get $FEAT_I32) (local.get $f5))
    (i32.store offset=24 (global.get $FEAT_I32) (local.get $f6))
    (i32.store offset=28 (global.get $FEAT_I32) (local.get $f7))
    (i32.store offset=32 (global.get $FEAT_I32) (local.get $f8))
    (i32.store offset=36 (global.get $FEAT_I32) (local.get $f9))
    (i32.store offset=40 (global.get $FEAT_I32) (local.get $f10))
    (i32.store offset=44 (global.get $FEAT_I32) (local.get $f11))
    (i32.store offset=48 (global.get $FEAT_I32) (local.get $f12))
    (i32.store offset=52 (global.get $FEAT_I32) (local.get $f13))
    (i32.store offset=56 (global.get $FEAT_I32) (local.get $f14))
    (i32.store offset=60 (global.get $FEAT_I32) (local.get $f15))

    ;; Pack 16 clamped bytes into $FEAT_I8
    (i32.store8 offset=0  (global.get $FEAT_I8) (local.get $f0))
    (i32.store8 offset=1  (global.get $FEAT_I8) (local.get $f1))
    (i32.store8 offset=2  (global.get $FEAT_I8) (local.get $f2))
    (i32.store8 offset=3  (global.get $FEAT_I8) (local.get $f3))
    (i32.store8 offset=4  (global.get $FEAT_I8) (local.get $f4))
    (i32.store8 offset=5  (global.get $FEAT_I8) (local.get $f5))
    (i32.store8 offset=6  (global.get $FEAT_I8) (local.get $f6))
    (i32.store8 offset=7  (global.get $FEAT_I8) (local.get $f7))
    (i32.store8 offset=8  (global.get $FEAT_I8) (local.get $f8))
    (i32.store8 offset=9  (global.get $FEAT_I8) (local.get $f9))
    (i32.store8 offset=10 (global.get $FEAT_I8) (local.get $f10))
    (i32.store8 offset=11 (global.get $FEAT_I8) (local.get $f11))
    (i32.store8 offset=12 (global.get $FEAT_I8) (local.get $f12))
    (i32.store8 offset=13 (global.get $FEAT_I8) (local.get $f13))
    (i32.store8 offset=14 (global.get $FEAT_I8) (local.get $f14))
    (i32.store8 offset=15 (global.get $FEAT_I8) (local.get $f15))

    ;; Baseline-center features against claimed UA profile via i8x16.relaxed_laneselect!
    ;; Load raw features & UA baseline; subtract baseline only where raw > baseline (valid 0x00/0xFF mask)
    (local.set $raw_vec (v128.load (global.get $FEAT_I8)))
    (local.set $base_vec
      (v128.load (i32.add (global.get $BASE_PROF) (i32.shl (i32.and (local.get $ua) (i32.const 3)) (i32.const 4)))))
    (local.set $ua_mask (i8x16.gt_s (local.get $raw_vec) (local.get $base_vec)))
    (local.set $adj_vec
      (i8x16.relaxed_laneselect
        (i8x16.sub_sat_s (local.get $raw_vec) (local.get $base_vec))
        (i8x16.sub_sat_s (local.get $raw_vec) (i8x16.splat (i32.const 12)))
        (local.get $ua_mask)))
    (v128.store (global.get $FEAT_I8) (local.get $adj_vec))

    (local.get $ja4_hash)
  )

  ;; ==========================================================================
  ;; Relaxed-SIMD 4-head linear bot scorer using i32x4.relaxed_dot_i8x16_i7x16_add_s
  ;; Computes sum over 4 specialist heads (TLS, H2-Akamai, Cross-Layer, Behavior)
  ;; ==========================================================================
  (func $score_linear_relaxed (result i32)
    (local $feat v128)
    (local $head i32)
    (local $w_ptr i32)
    (local $acc_pos v128)
    (local $acc_neg v128)
    (local $diff v128)
    (local $zero v128)
    (local $sum i32)

    (local.set $feat (v128.load (global.get $FEAT_I8)))
    (local.set $zero (v128.const i32x4 0 0 0 0))
    (local.set $acc_pos (local.get $zero))
    (local.set $acc_neg (local.get $zero))

    (local.set $head (i32.const 0))
    (loop $head_loop
      (local.set $w_ptr (i32.add (global.get $W_BASE) (i32.shl (local.get $head) (i32.const 5))))
      ;; Wasm 3.0 relaxed dot product: feat (signed i8) . W_pos (i7 in [0..127])
      (local.set $acc_pos
        (i32x4.relaxed_dot_i8x16_i7x16_add_s
          (local.get $feat)
          (v128.load offset=0 (local.get $w_ptr))
          (local.get $acc_pos)))
      (local.set $acc_neg
        (i32x4.relaxed_dot_i8x16_i7x16_add_s
          (local.get $feat)
          (v128.load offset=16 (local.get $w_ptr))
          (local.get $acc_neg)))

      (local.set $head (i32.add (local.get $head) (i32.const 1)))
      (i32.lt_u (local.get $head) (i32.const 4))
      (@metadata.code.branch_hint "\01")
      (br_if $head_loop)
    )

    ;; Subtract negative weights and clamp negative lanes to 0 via i32x4.relaxed_laneselect
    (local.set $diff (i32x4.sub (local.get $acc_pos) (local.get $acc_neg)))
    (local.set $diff
      (i32x4.relaxed_laneselect
        (local.get $diff)
        (local.get $zero)
        (i32x4.gt_s (local.get $diff) (local.get $zero))))

    ;; Horizontal sum of 4 i32 lanes, scaled down to [0..600]
    (local.set $sum
      (i32.add
        (i32.add (i32x4.extract_lane 0 (local.get $diff)) (i32x4.extract_lane 1 (local.get $diff)))
        (i32.add (i32x4.extract_lane 2 (local.get $diff)) (i32x4.extract_lane 3 (local.get $diff)))))
    (i32.shr_s (local.get $sum) (i32.const 7))
  )

  ;; ==========================================================================
  ;; Evaluate 4-tree GBDT ensemble over $FEAT_I32 with branch hints
  ;; ==========================================================================
  (func $score_gbdt_trees (result i32)
    (local $t i32) (local $node i32)
    (local $ptr i32) (local $feat_idx i32)
    (local $thr i32) (local $fval i32)
    (local $total i32)

    (local.set $total (i32.const 0))
    (local.set $t (i32.const 0))
    (loop $tree_loop
      (local.set $node (i32.const 0))
      (loop $walk_loop
        (local.set $ptr
          (i32.add
            (i32.add (global.get $TREE_BASE) (i32.shl (local.get $t) (i32.const 8)))
            (i32.shl (local.get $node) (i32.const 4))))
        (local.set $feat_idx (i32.load offset=0 (local.get $ptr)))
        (local.set $thr      (i32.load offset=4 (local.get $ptr)))

        ;; Leaf node check (feat_idx < 0)
        (i32.lt_s (local.get $feat_idx) (i32.const 0))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $total (i32.add (local.get $total) (local.get $thr)))
          )
          (else
            (local.set $fval
              (i32.load (i32.add (global.get $FEAT_I32) (i32.shl (local.get $feat_idx) (i32.const 2)))))
            ;; Normal traffic tends to stay below anomaly threshold (left branch)
            (i32.le_s (local.get $fval) (local.get $thr))
            (@metadata.code.branch_hint "\01")
            (if
              (then (local.set $node (i32.load offset=8 (local.get $ptr))))
              (else (local.set $node (i32.load offset=12 (local.get $ptr))))
            )
            (br $walk_loop)
          )
        )
      )
      (local.set $t (i32.add (local.get $t) (i32.const 1)))
      (i32.lt_u (local.get $t) (i32.const 4))
      (@metadata.code.branch_hint "\01")
      (br_if $tree_loop)
    )
    (local.get $total)
  )

  ;; ==========================================================================
  ;; Edge enforcement action classifier from calibrated risk score [0..1000]
  ;;   0 = ALLOW       (score < 260)
  ;;   1 = MONITOR     (260 <= score < 500)
  ;;   2 = CHALLENGE   (500 <= score < 760)
  ;;   3 = BLOCK       (score >= 760)
  ;; ==========================================================================
  (func $classify_edge_action (param $score i32) (result i32)
    ;; Fast path: most edge CDN traffic is legitimate human browsers
    (i32.lt_s (local.get $score) (i32.const 260))
    (@metadata.code.branch_hint "\01")
    (if (then (return (i32.const 0))))

    ;; Severe bot / DDoS immediate block (cold path)
    (i32.ge_s (local.get $score) (i32.const 760))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const 3))))

    (if (i32.ge_s (local.get $score) (i32.const 500))
      (then (return (i32.const 2))))

    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Exported benchmark(): pure, idempotent, zero imports, returns u64 checksum
  ;; Evaluates 4,096 simulated edge TLS+H2 connections across 6 traffic profiles
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $i i32) (local $r i32) (local $arch i32)
    (local $fp_hash i32)
    (local $lin_score i32) (local $tree_score i32) (local $raw_score i32)
    (local $risk_f f32) (local $risk_score i32)
    (local $action i32)
    (local $idx i32)
    (local $score_sum i64)
    (local $h i64)

    ;; Reset deterministic PRNG & tables
    (global.set $rng_state (i64.const 0x616b616d61696832))
    (call $init_trees)

    ;; Zero counters and 6x4 confusion matrix
    (local.set $i (i32.const 0))
    (loop $zero_stats
      (i32.store (i32.add (global.get $ACTION_CNT) (local.get $i)) (i32.const 0))
      (i32.store (i32.add (global.get $CONFUSION) (local.get $i)) (i32.const 0))
      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (i32.lt_u (local.get $i) (i32.const 128))
      (@metadata.code.branch_hint "\01")
      (br_if $zero_stats)
    )

    (local.set $h (i64.const 14695981039346656037))
    (local.set $score_sum (i64.const 0))

    ;; Stream 4,096 edge connections with realistic traffic mix:
    ;;   ~64% human browsers (Chrome 36%, Firefox 15%, Safari 13%)
    ;;   ~12% headless stealth automation
    ;;   ~14% spoofed-UA Go/Python scrapers
    ;;   ~10% legacy TLS 1.2 / malformed H2 botnet
    (local.set $i (i32.const 0))
    (loop $conn_loop
      (local.set $r (call $next_u32 (i32.const 100)))
      (if (i32.lt_u (local.get $r) (i32.const 36))
        (then (local.set $arch (i32.const 0)))
        (else
          (if (i32.lt_u (local.get $r) (i32.const 51))
            (then (local.set $arch (i32.const 1)))
            (else
              (if (i32.lt_u (local.get $r) (i32.const 64))
                (then (local.set $arch (i32.const 2)))
                (else
                  (if (i32.lt_u (local.get $r) (i32.const 76))
                    (then (local.set $arch (i32.const 3)))
                    (else
                      (if (i32.lt_u (local.get $r) (i32.const 90))
                        (then (local.set $arch (i32.const 4)))
                        (else (local.set $arch (i32.const 5)))
                      )
                    )
                  )
                )
              )
            )
          )
        )
      )

      (call $synth_connection (local.get $arch))
      (local.set $fp_hash (call $extract_features))
      (local.set $lin_score (call $score_linear_relaxed))
      (local.set $tree_score (call $score_gbdt_trees))
      (local.set $raw_score (i32.add (local.get $lin_score) (local.get $tree_score)))

      ;; Smooth rational calibration curve -> [0..1000] via nontrapping fptoint
      ;; risk = 1000 * max(raw, 0) / (max(raw, 0) + 320)
      (local.set $risk_f (f32.max (f32.convert_i32_s (local.get $raw_score)) (f32.const 0.0)))
      (local.set $risk_score
        (i32.trunc_sat_f32_u
          (f32.div
            (f32.mul (local.get $risk_f) (f32.const 1000.0))
            (f32.add (local.get $risk_f) (f32.const 320.0)))))

      (local.set $action (call $classify_edge_action (local.get $risk_score)))
      (local.set $score_sum (i64.add (local.get $score_sum) (i64.extend_i32_u (local.get $risk_score))))

      ;; Update action counters
      (i32.store
        (i32.add (global.get $ACTION_CNT) (i32.shl (local.get $action) (i32.const 2)))
        (i32.add
          (i32.load (i32.add (global.get $ACTION_CNT) (i32.shl (local.get $action) (i32.const 2))))
          (i32.const 1)))

      ;; Update 6x4 archetype-action confusion matrix
      (local.set $idx (i32.add (i32.shl (local.get $arch) (i32.const 2)) (local.get $action)))
      (i32.store
        (i32.add (global.get $CONFUSION) (i32.shl (local.get $idx) (i32.const 2)))
        (i32.add
          (i32.load (i32.add (global.get $CONFUSION) (i32.shl (local.get $idx) (i32.const 2))))
          (i32.const 1)))

      ;; Log high-risk fingerprint hashes (cold path)
      (i32.ge_u (local.get $action) (i32.const 2))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $h
            (call $fnv_mix (local.get $h)
              (i64.or
                (i64.shl (i64.extend_i32_u (local.get $fp_hash)) (i64.const 16))
                (i64.extend_i32_u (i32.or (i32.shl (local.get $action) (i32.const 12)) (local.get $risk_score))))))
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 4096))
      (@metadata.code.branch_hint "\01")
      (br_if $conn_loop)
    )

    ;; Fold aggregate score sum, action counts, and confusion matrix into final u64 checksum
    (local.set $h (call $fnv_mix (local.get $h) (local.get $score_sum)))
    (local.set $i (i32.const 0))
    (loop $fold_act
      (local.set $h
        (call $fnv_mix (local.get $h)
          (i64.extend_i32_u (i32.load (i32.add (global.get $ACTION_CNT) (i32.shl (local.get $i) (i32.const 2)))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 4))
      (@metadata.code.branch_hint "\01")
      (br_if $fold_act)
    )
    (local.set $i (i32.const 0))
    (loop $fold_conf
      (local.set $h
        (call $fnv_mix (local.get $h)
          (i64.extend_i32_u (i32.load (i32.add (global.get $CONFUSION) (i32.shl (local.get $i) (i32.const 2)))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 24))
      (@metadata.code.branch_hint "\01")
      (br_if $fold_conf)
    )

    (local.get $h)
  )
)
