;; Multi-dialect INI / .gitconfig section parser with backslash line continuations,
;; inline #/; comments, case-folded sections/keys with case-preserving subsections,
;; typed scalar parsing (bool, signed decimal/hex/size-suffix int, escaped strings),
;; span table construction, and last-wins section/key resolution.
;; Pure WebAssembly 1.0 MVP (zero imports, deterministic, idempotent).

(module
  (memory (export "memory") 4)

  ;; Memory map constants:
  ;; 0x00000 .. 0x01FFF : Embedded base .gitconfig + INI corpus (NUL-terminated)
  ;; 0x02000 .. 0x0BFFF : Assembled raw input buffer (up to 40 KiB)
  ;; 0x0C000 .. 0x15FFF : Normalized string/value pool (up to 40 KiB)
  ;; 0x16000 .. 0x35FFF : Span table (up to 4096 entries x 32 bytes = 128 KiB)
  ;; 0x36000 .. 0x37FFF : Logical line scratch buffer (8 KiB)

  (data (i32.const 0)
    "# Global git and service configuration corpus\n"
    "; Semi-colon comment line with [fake-section]\n"
    "[core]\n"
    "\trepositoryformatversion = 0\n"
    "\tfilemode = true ; inline semicolon comment\n"
    "\tbare = false # inline hash comment\n"
    "\tlogallrefupdates = yes\n"
    "\tpackedGitLimit = 512m\n"
    "\tbigFileThreshold = 64M\n"
    "\tdeltaBaseCacheLimit = 96m\n"
    "\tautocrlf = input\n"
    "\tfsmonitor = off\n"
    "\tmultiPackIndex\n"
    "\tpager = \"less -FRX --tabs=4 # keep hash inside quotes ; and semicolon\"\n"
    "\tattributesFile = \"/etc/git/\\\n"
    "global-attributes\\twith\\\\escapes\\\"quoted\\\"\"\n"
    "\n"
    "[user]\n"
    "\tname = Ada Lovelace\n"
    "\temail = ada@analytical.engine\n"
    "\tsigningKey = 0x1A2B3C4D\n"
    "\n"
    "[remote \"origin\"]\n"
    "\turl = https://git.example.org/wasm-fyi/glorp.git\n"
    "\tfetch = +refs/heads/*:refs/remotes/origin/*\n"
    "\tprune = on\n"
    "\ttimeout = 120\n"
    "\n"
    "[remote \"Upstream/Mirror-01\"]\n"
    "\turl = ssh://git@mirror.example.org:2222/\\\n"
    "org/repo-mirror.git # trailing comment after continuation\n"
    "\tfetch = +refs/tags/*:refs/tags/*\n"
    "\tpartialCloneFilter = blob:limit=256k\n"
    "\n"
    "[branch \"main\"]\n"
    "\tremote = origin\n"
    "\tmerge = refs/heads/main\n"
    "\trebase = true\n"
    "\n"
    "[alias]\n"
    "\tlg = \"log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s' \\\n"
    "--abbrev-commit --date=relative\"\n"
    "\tst = status -sb\n"
    "\tco = checkout\n"
    "\tbr = branch -vv\n"
    "\n"
    "[http \"https://internal.corp:8443/git/\"]\n"
    "\tpostBuffer = 1G\n"
    "\tmaxRequests = 16\n"
    "\tsslVerify = true\n"
    "\tlowSpeedLimit = 1024\n"
    "\tlowSpeedTime = 30\n"
    "\tproxy = \"http://proxy.internal:3128\"\n"
    "\n"
    "[Service.Runtime]\n"
    "Workers: 12\n"
    "MaxMemory: 2g ; INI colon dialect with size suffix\n"
    "GracefulTimeout: 45\n"
    "EnableMetrics: yes\n"
    "BindAddress: 0.0.0.0:9090 # listen socket\n"
    "Description: \"High-throughput worker pool \\\n"
    "spanning multiple shards\\nwith escapes\"\n"
    "\n"
    "[Database.Primary]\n"
    "Host: db-primary.internal\n"
    "Port: 5432\n"
    "PoolSize: 64\n"
    "ReadOnly: no\n"
    "RetryBudget: -1\n"
    "HexFlags: 0xdeadbeef\n"
    "CacheBytes: 384k\n"
    "\n"
    "[core]\n"
    "; Override earlier [core] values (tests last-wins lookup)\n"
    "\tpackedGitLimit = 768m\n"
    "\tfsmonitor = true\n"
    "\00"
  )

  ;; Templates for procedural expansion (stored at 0x01800+)
  (data (i32.const 0x1800) "\n[remote \"shard-\00")
  (data (i32.const 0x1820) "\"]\n\turl = https://s\00")
  (data (i32.const 0x1840) ".git.internal/\\\nrepo-\00")
  (data (i32.const 0x1860) ".git # shard endpoint\n\tbufferSize = \00")
  (data (i32.const 0x1890) "k\n\tretries = \00")
  (data (i32.const 0x18A8) "\n\tenabled = \00")
  (data (i32.const 0x18C0) "\n\tmask = 0x\00")
  (data (i32.const 0x18D8) "\n\tnote = \"shard \\\"#\00")
  (data (i32.const 0x18F8) "\\\"; active \\\nnode\\tOK\"\n\tkeepAlive\n\00")
  (data (i32.const 0x1928) "true\00")
  (data (i32.const 0x1930) "false\00")
  (data (i32.const 0x1938) "yes\00")
  (data (i32.const 0x1940) "no\00")
  (data (i32.const 0x1948) "on\00")
  (data (i32.const 0x1950) "off\00")

  ;; Query keys for last-wins resolution (at 0x1A00+)
  (data (i32.const 0x1A00) "core\00")
  (data (i32.const 0x1A10) "packedgitlimit\00")
  (data (i32.const 0x1A28) "fsmonitor\00")
  (data (i32.const 0x1A38) "multipackindex\00")
  (data (i32.const 0x1A50) "database\00")
  (data (i32.const 0x1A60) "Primary\00")
  (data (i32.const 0x1A70) "hexflags\00")
  (data (i32.const 0x1A80) "cachebytes\00")
  (data (i32.const 0x1A90) "remote\00")
  (data (i32.const 0x1AA0) "shard-19\00")
  (data (i32.const 0x1AB0) "buffersize\00")
  (data (i32.const 0x1AC0) "mask\00")
  (data (i32.const 0x1AD0) "http\00")
  (data (i32.const 0x1AE0) "https://internal.corp:8443/git/\00")
  (data (i32.const 0x1B10) "postbuffer\00")

  ;; Mutable internal state (reset at start of benchmark)
  (global $raw_len (mut i32) (i32.const 0))
  (global $pool_ptr (mut i32) (i32.const 0x0C000))
  (global $span_count (mut i32) (i32.const 0))
  (global $cur_sec_hash (mut i32) (i32.const 0))
  (global $cur_sub_hash (mut i32) (i32.const 0))
  (global $line_count (mut i32) (i32.const 0))
  (global $cont_count (mut i32) (i32.const 0))
  (global $comment_count (mut i32) (i32.const 0))

  ;; Scalar parse return registers (avoids multi-value for strict MVP)
  (global $parsed_type (mut i32) (i32.const 0))
  (global $parsed_val (mut i64) (i64.const 0))

  ;; ============================================================
  ;; Helper utilities
  ;; ============================================================

  ;; ASCII lowercase
  (func $to_lower (param $c i32) (result i32)
    (if (result i32)
      (i32.and
        (i32.ge_u (local.get $c) (i32.const 65))
        (i32.le_u (local.get $c) (i32.const 90)))
      (then (i32.add (local.get $c) (i32.const 32)))
      (else (local.get $c))
    )
  )

  ;; Is horizontal whitespace (' ' or '\t' or '\r')
  (func $is_hspace (param $c i32) (result i32)
    (i32.or
      (i32.or
        (i32.eq (local.get $c) (i32.const 32))
        (i32.eq (local.get $c) (i32.const 9)))
      (i32.eq (local.get $c) (i32.const 13)))
  )

  ;; FNV-1a 32-bit hash over [ptr, ptr+len), optional case-folding
  (func $fnv32 (param $ptr i32) (param $len i32) (param $fold i32) (result i32)
    (local $h i32)
    (local $i i32)
    (local $c i32)
    (local.set $h (i32.const 0x811c9dc5))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $c (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
        (if (local.get $fold)
          (then (local.set $c (call $to_lower (local.get $c))))
        )
        (local.set $h (i32.mul (i32.xor (local.get $h) (local.get $c)) (i32.const 0x01000193)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; FNV-1a 32-bit hash of a NUL-terminated string
  (func $fnv32_cstr (param $ptr i32) (param $fold i32) (result i32)
    (local $len i32)
    (local.set $len (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.eqz (i32.load8_u (i32.add (local.get $ptr) (local.get $len)))))
        (local.set $len (i32.add (local.get $len) (i32.const 1)))
        (br $lp)
      )
    )
    (call $fnv32 (local.get $ptr) (local.get $len) (local.get $fold))
  )

  ;; FNV-1a 64-bit hash over [ptr, ptr+len)
  (func $fnv64 (param $ptr i32) (param $len i32) (result i64)
    (local $h i64)
    (local $i i32)
    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor
              (local.get $h)
              (i64.extend_i32_u (i32.load8_u (i32.add (local.get $ptr) (local.get $i)))))
            (i64.const 0x100000001b3)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; Case-insensitive compare of buffer [ptr, len) against NUL-terminated lowercase string cstr
  (func $eq_icase_cstr (param $ptr i32) (param $len i32) (param $cstr i32) (result i32)
    (local $i i32)
    (local $a i32)
    (local $b i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (local.set $b (i32.load8_u (i32.add (local.get $cstr) (local.get $i))))
        (if (i32.eq (local.get $i) (local.get $len))
          (then
            (return (i32.eqz (local.get $b)))
          )
        )
        (if (i32.eqz (local.get $b))
          (then (return (i32.const 0)))
        )
        (local.set $a (call $to_lower (i32.load8_u (i32.add (local.get $ptr) (local.get $i)))))
        (if (i32.ne (local.get $a) (local.get $b))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const 0)
  )

  ;; Append NUL-terminated string from src to raw input buffer at 0x02000 + $raw_len
  (func $append_cstr (param $src i32)
    (local $c i32)
    (local $dst i32)
    (local.set $dst (i32.add (i32.const 0x02000) (global.get $raw_len)))
    (block $done
      (loop $lp
        (local.set $c (i32.load8_u (local.get $src)))
        (br_if $done (i32.eqz (local.get $c)))
        (i32.store8 (local.get $dst) (local.get $c))
        (local.set $src (i32.add (local.get $src) (i32.const 1)))
        (local.set $dst (i32.add (local.get $dst) (i32.const 1)))
        (global.set $raw_len (i32.add (global.get $raw_len) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Append unsigned decimal integer to raw input buffer
  (func $append_u32 (param $v i32)
    (local $buf i32)
    (local $n i32)
    (local $dst i32)
    (local.set $buf (i32.const 0x37F00))
    (local.set $n (i32.const 0))
    (if (i32.eqz (local.get $v))
      (then
        (i32.store8 (i32.add (i32.const 0x02000) (global.get $raw_len)) (i32.const 48))
        (global.set $raw_len (i32.add (global.get $raw_len) (i32.const 1)))
        (return)
      )
    )
    (block $d1
      (loop $l1
        (br_if $d1 (i32.eqz (local.get $v)))
        (i32.store8
          (i32.add (local.get $buf) (local.get $n))
          (i32.add (i32.const 48) (i32.rem_u (local.get $v) (i32.const 10))))
        (local.set $v (i32.div_u (local.get $v) (i32.const 10)))
        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (br $l1)
      )
    )
    (local.set $dst (i32.add (i32.const 0x02000) (global.get $raw_len)))
    (block $d2
      (loop $l2
        (br_if $d2 (i32.eqz (local.get $n)))
        (local.set $n (i32.sub (local.get $n) (i32.const 1)))
        (i32.store8 (local.get $dst) (i32.load8_u (i32.add (local.get $buf) (local.get $n))))
        (local.set $dst (i32.add (local.get $dst) (i32.const 1)))
        (global.set $raw_len (i32.add (global.get $raw_len) (i32.const 1)))
        (br $l2)
      )
    )
  )

  ;; Append 8-char hex representation of u32
  (func $append_hex32 (param $v i32)
    (local $shift i32)
    (local $nib i32)
    (local $ch i32)
    (local.set $shift (i32.const 28))
    (block $done
      (loop $lp
        (local.set $nib (i32.and (i32.shr_u (local.get $v) (local.get $shift)) (i32.const 15)))
        (if (i32.lt_u (local.get $nib) (i32.const 10))
          (then (local.set $ch (i32.add (i32.const 48) (local.get $nib))))
          (else (local.set $ch (i32.add (i32.const 87) (local.get $nib))))
        )
        (i32.store8 (i32.add (i32.const 0x02000) (global.get $raw_len)) (local.get $ch))
        (global.set $raw_len (i32.add (global.get $raw_len) (i32.const 1)))
        (br_if $done (i32.eqz (local.get $shift)))
        (local.set $shift (i32.sub (local.get $shift) (i32.const 4)))
        (br $lp)
      )
    )
  )

  ;; Build deterministic ~10 KiB multi-dialect INI/.gitconfig input at 0x02000
  (func $build_corpus
    (local $i i32)
    (local $seed i32)
    (global.set $raw_len (i32.const 0))
    (call $append_cstr (i32.const 0))
    (local.set $seed (i32.const 0x9e3779b9))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 40)))
        (local.set $seed
          (i32.add
            (i32.mul (local.get $seed) (i32.const 1664525))
            (i32.const 1013904223)))
        ;; [remote "shard-<i>"]
        (call $append_cstr (i32.const 0x1800))
        (call $append_u32 (local.get $i))
        (call $append_cstr (i32.const 0x1820))
        (call $append_u32 (i32.rem_u (local.get $i) (i32.const 8)))
        (call $append_cstr (i32.const 0x1840))
        (call $append_u32 (local.get $i))
        (call $append_cstr (i32.const 0x1860))
        (call $append_u32 (i32.add (i32.const 64) (i32.and (local.get $seed) (i32.const 1023))))
        (call $append_cstr (i32.const 0x1890))
        (call $append_u32 (i32.add (i32.const 1) (i32.and (i32.shr_u (local.get $seed) (i32.const 10)) (i32.const 15))))
        (call $append_cstr (i32.const 0x18A8))
        (if (i32.and (local.get $i) (i32.const 1))
          (then (call $append_cstr (i32.const 0x1928)))
          (else (call $append_cstr (i32.const 0x1930)))
        )
        (call $append_cstr (i32.const 0x18C0))
        (call $append_hex32 (local.get $seed))
        (call $append_cstr (i32.const 0x18D8))
        (call $append_u32 (local.get $i))
        (call $append_cstr (i32.const 0x18F8))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ============================================================
  ;; Typed scalar parser
  ;; Inspects normalized value at [ptr, len).
  ;; Sets $parsed_type (0=string, 1=bool, 2=int/size) and $parsed_val.
  ;; ============================================================
  (func $parse_typed_scalar (param $ptr i32) (param $len i32) (param $was_quoted i32)
    (local $i i32)
    (local $c i32)
    (local $neg i32)
    (local $acc i64)
    (local $digits i32)
    (local $mult i64)
    (local $nib i32)

    ;; If explicitly quoted, always treat as string
    (if (local.get $was_quoted)
      (then
        (global.set $parsed_type (i32.const 0))
        (global.set $parsed_val (call $fnv64 (local.get $ptr) (local.get $len)))
        (return)
      )
    )

    ;; Check booleans: true/yes/on -> 1, false/no/off -> 0
    (if (i32.or
          (i32.or
            (call $eq_icase_cstr (local.get $ptr) (local.get $len) (i32.const 0x1928))
            (call $eq_icase_cstr (local.get $ptr) (local.get $len) (i32.const 0x1938)))
          (call $eq_icase_cstr (local.get $ptr) (local.get $len) (i32.const 0x1948)))
      (then
        (global.set $parsed_type (i32.const 1))
        (global.set $parsed_val (i64.const 1))
        (return)
      )
    )
    (if (i32.or
          (i32.or
            (call $eq_icase_cstr (local.get $ptr) (local.get $len) (i32.const 0x1930))
            (call $eq_icase_cstr (local.get $ptr) (local.get $len) (i32.const 0x1940)))
          (call $eq_icase_cstr (local.get $ptr) (local.get $len) (i32.const 0x1950)))
      (then
        (global.set $parsed_type (i32.const 1))
        (global.set $parsed_val (i64.const 0))
        (return)
      )
    )

    ;; Check empty
    (if (i32.eqz (local.get $len))
      (then
        (global.set $parsed_type (i32.const 0))
        (global.set $parsed_val (i64.const 0))
        (return)
      )
    )

    ;; Try signed integer / hex / size-suffix (k/m/g)
    (local.set $i (i32.const 0))
    (local.set $neg (i32.const 0))
    (local.set $c (i32.load8_u (local.get $ptr)))
    (if (i32.eq (local.get $c) (i32.const 45)) ;; '-'
      (then
        (local.set $neg (i32.const 1))
        (local.set $i (i32.const 1))
      )
      (else
        (if (i32.eq (local.get $c) (i32.const 43)) ;; '+'
          (then (local.set $i (i32.const 1)))
        )
      )
    )

    ;; Hex check: 0x...
    (if (i32.and
          (i32.gt_u (i32.sub (local.get $len) (local.get $i)) (i32.const 2))
          (i32.and
            (i32.eq (i32.load8_u (i32.add (local.get $ptr) (local.get $i))) (i32.const 48))
            (i32.eq (call $to_lower (i32.load8_u (i32.add (local.get $ptr) (i32.add (local.get $i) (i32.const 1))))) (i32.const 120))))
      (then
        (local.set $i (i32.add (local.get $i) (i32.const 2)))
        (local.set $acc (i64.const 0))
        (local.set $digits (i32.const 0))
        (block $hex_fail
          (block $hex_done
            (loop $hlp
              (br_if $hex_done (i32.ge_u (local.get $i) (local.get $len)))
              (local.set $c (call $to_lower (i32.load8_u (i32.add (local.get $ptr) (local.get $i)))))
              (if (i32.and (i32.ge_u (local.get $c) (i32.const 48)) (i32.le_u (local.get $c) (i32.const 57)))
                (then (local.set $nib (i32.sub (local.get $c) (i32.const 48))))
                (else
                  (if (i32.and (i32.ge_u (local.get $c) (i32.const 97)) (i32.le_u (local.get $c) (i32.const 102)))
                    (then (local.set $nib (i32.sub (local.get $c) (i32.const 87))))
                    (else (br $hex_fail))
                  )
                )
              )
              (local.set $acc (i64.or (i64.shl (local.get $acc) (i64.const 4)) (i64.extend_i32_u (local.get $nib))))
              (local.set $digits (i32.add (local.get $digits) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $hlp)
            )
          )
          (if (i32.gt_u (local.get $digits) (i32.const 0))
            (then
              (if (local.get $neg)
                (then (local.set $acc (i64.sub (i64.const 0) (local.get $acc))))
              )
              (global.set $parsed_type (i32.const 2))
              (global.set $parsed_val (local.get $acc))
              (return)
            )
          )
        )
      )
    )

    ;; Decimal + optional k/m/g suffix
    (local.set $acc (i64.const 0))
    (local.set $digits (i32.const 0))
    (local.set $mult (i64.const 1))
    (block $dec_fail
      (block $dec_done
        (loop $dlp
          (br_if $dec_done (i32.ge_u (local.get $i) (local.get $len)))
          (local.set $c (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
          (if (i32.and (i32.ge_u (local.get $c) (i32.const 48)) (i32.le_u (local.get $c) (i32.const 57)))
            (then
              (local.set $acc
                (i64.add
                  (i64.mul (local.get $acc) (i64.const 10))
                  (i64.extend_i32_u (i32.sub (local.get $c) (i32.const 48)))))
              (local.set $digits (i32.add (local.get $digits) (i32.const 1)))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $dlp)
            )
          )
          ;; Check trailing k/m/g suffix if last character
          (if (i32.and
                (i32.gt_u (local.get $digits) (i32.const 0))
                (i32.eq (i32.add (local.get $i) (i32.const 1)) (local.get $len)))
            (then
              (local.set $c (call $to_lower (local.get $c)))
              (if (i32.eq (local.get $c) (i32.const 107)) ;; 'k'
                (then
                  (local.set $mult (i64.const 1024))
                  (br $dec_done)
                )
              )
              (if (i32.eq (local.get $c) (i32.const 109)) ;; 'm'
                (then
                  (local.set $mult (i64.const 1048576))
                  (br $dec_done)
                )
              )
              (if (i32.eq (local.get $c) (i32.const 103)) ;; 'g'
                (then
                  (local.set $mult (i64.const 1073741824))
                  (br $dec_done)
                )
              )
            )
          )
          (br $dec_fail)
        )
      )
      (if (i32.gt_u (local.get $digits) (i32.const 0))
        (then
          (local.set $acc (i64.mul (local.get $acc) (local.get $mult)))
          (if (local.get $neg)
            (then (local.set $acc (i64.sub (i64.const 0) (local.get $acc))))
          )
          (global.set $parsed_type (i32.const 2))
          (global.set $parsed_val (local.get $acc))
          (return)
        )
      )
    )

    ;; Fallback: string scalar
    (global.set $parsed_type (i32.const 0))
    (global.set $parsed_val (call $fnv64 (local.get $ptr) (local.get $len)))
  )

  ;; Record one span entry into table at 0x16000
  (func $emit_span
    (param $key_hash i32)
    (param $val_off i32)
    (param $val_len i32)
    (param $val_type i32)
    (param $scalar_val i64)
    (local $base i32)
    (if (i32.ge_u (global.get $span_count) (i32.const 4096))
      (then (return))
    )
    (local.set $base
      (i32.add (i32.const 0x16000) (i32.shl (global.get $span_count) (i32.const 5))))
    (i32.store (local.get $base) (global.get $cur_sec_hash))
    (i32.store (i32.add (local.get $base) (i32.const 4)) (global.get $cur_sub_hash))
    (i32.store (i32.add (local.get $base) (i32.const 8)) (local.get $key_hash))
    (i32.store (i32.add (local.get $base) (i32.const 12)) (local.get $val_off))
    (i32.store (i32.add (local.get $base) (i32.const 16)) (local.get $val_len))
    (i32.store (i32.add (local.get $base) (i32.const 20)) (local.get $val_type))
    (i64.store (i32.add (local.get $base) (i32.const 24)) (local.get $scalar_val))
    (global.set $span_count (i32.add (global.get $span_count) (i32.const 1)))
  )

  ;; Parse section header line starting at [buf + pos, end) where buf[pos] == '['
  ;; Supports [section], [section.subsection], and [section "subsection"] with \" and \\ escapes.
  (func $parse_section_header (param $buf i32) (param $pos i32) (param $end i32)
    (local $sec_start i32)
    (local $sec_len i32)
    (local $sub_out i32)
    (local $sub_len i32)
    (local $c i32)
    (local $has_sub i32)

    ;; Skip '['
    (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
    ;; Skip leading horizontal whitespace
    (block $ws_done
      (loop $ws
        (br_if $ws_done (i32.ge_u (local.get $pos) (local.get $end)))
        (br_if $ws_done (i32.eqz (call $is_hspace (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $ws)
      )
    )

    ;; Scan section name until ']', '.', space, or '"'
    (local.set $sec_start (i32.add (local.get $buf) (local.get $pos)))
    (local.set $sec_len (i32.const 0))
    (block $sec_done
      (loop $slp
        (br_if $sec_done (i32.ge_u (local.get $pos) (local.get $end)))
        (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
        (br_if $sec_done (i32.eq (local.get $c) (i32.const 93)))  ;; ']'
        (br_if $sec_done (i32.eq (local.get $c) (i32.const 46)))  ;; '.'
        (br_if $sec_done (i32.eq (local.get $c) (i32.const 34)))  ;; '"'
        (br_if $sec_done (call $is_hspace (local.get $c)))
        (local.set $sec_len (i32.add (local.get $sec_len) (i32.const 1)))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $slp)
      )
    )
    (global.set $cur_sec_hash (call $fnv32 (local.get $sec_start) (local.get $sec_len) (i32.const 1)))
    (global.set $cur_sub_hash (i32.const 0))
    (local.set $has_sub (i32.const 0))

    ;; Skip whitespace after section name
    (block $ws2_done
      (loop $ws2
        (br_if $ws2_done (i32.ge_u (local.get $pos) (local.get $end)))
        (br_if $ws2_done (i32.eqz (call $is_hspace (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $ws2)
      )
    )

    (if (i32.ge_u (local.get $pos) (local.get $end))
      (then (return))
    )

    (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
    ;; Case 1: dotted subsection [Section.Subsection]
    (if (i32.eq (local.get $c) (i32.const 46))
      (then
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (local.set $sub_out (i32.add (local.get $buf) (local.get $pos)))
        (local.set $sub_len (i32.const 0))
        (block $dot_done
          (loop $dlp
            (br_if $dot_done (i32.ge_u (local.get $pos) (local.get $end)))
            (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
            (br_if $dot_done (i32.eq (local.get $c) (i32.const 93)))
            (local.set $sub_len (i32.add (local.get $sub_len) (i32.const 1)))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (br $dlp)
          )
        )
        (global.set $cur_sub_hash (call $fnv32 (local.get $sub_out) (local.get $sub_len) (i32.const 0)))
        (return)
      )
    )

    ;; Case 2: quoted subsection [section "subsection"] with escape handling
    (if (i32.eq (local.get $c) (i32.const 34))
      (then
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (local.set $sub_out (global.get $pool_ptr))
        (local.set $sub_len (i32.const 0))
        (block $q_done
          (loop $qlp
            (br_if $q_done (i32.ge_u (local.get $pos) (local.get $end)))
            (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
            (br_if $q_done (i32.eq (local.get $c) (i32.const 34)))
            (if (i32.eq (local.get $c) (i32.const 92)) ;; '\'
              (then
                (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
                (br_if $q_done (i32.ge_u (local.get $pos) (local.get $end)))
                (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
              )
            )
            (i32.store8 (i32.add (local.get $sub_out) (local.get $sub_len)) (local.get $c))
            (local.set $sub_len (i32.add (local.get $sub_len) (i32.const 1)))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (br $qlp)
          )
        )
        (global.set $pool_ptr (i32.add (global.get $pool_ptr) (local.get $sub_len)))
        (global.set $cur_sub_hash (call $fnv32 (local.get $sub_out) (local.get $sub_len) (i32.const 0)))
      )
    )
  )

  ;; Parse one logical (continuation-joined) line at [buf, buf+len)
  (func $parse_logical_line (param $buf i32) (param $len i32)
    (local $pos i32)
    (local $c i32)
    (local $key_start i32)
    (local $key_end i32)
    (local $key_hash i32)
    (local $val_start i32)
    (local $val_len i32)
    (local $in_quote i32)
    (local $saw_quote i32)
    (local $last_non_ws i32)
    (local $next_c i32)

    (local.set $pos (i32.const 0))
    ;; Skip leading horizontal whitespace
    (block $lead_done
      (loop $lead
        (br_if $lead_done (i32.ge_u (local.get $pos) (local.get $len)))
        (br_if $lead_done (i32.eqz (call $is_hspace (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $lead)
      )
    )

    ;; Blank line?
    (if (i32.ge_u (local.get $pos) (local.get $len))
      (then (return))
    )

    (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
    ;; Full-line comment (# or ;)
    (if (i32.or (i32.eq (local.get $c) (i32.const 35)) (i32.eq (local.get $c) (i32.const 59)))
      (then
        (global.set $comment_count (i32.add (global.get $comment_count) (i32.const 1)))
        (return)
      )
    )

    ;; Section header
    (if (i32.eq (local.get $c) (i32.const 91)) ;; '['
      (then
        (call $parse_section_header (local.get $buf) (local.get $pos) (local.get $len))
        (return)
      )
    )

    ;; Key scan: up to '=', ':', '#', ';', or end-of-line
    (local.set $key_start (local.get $pos))
    (block $key_done
      (loop $klp
        (br_if $key_done (i32.ge_u (local.get $pos) (local.get $len)))
        (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
        (br_if $key_done (i32.eq (local.get $c) (i32.const 61))) ;; '='
        (br_if $key_done (i32.eq (local.get $c) (i32.const 58))) ;; ':'
        (br_if $key_done (i32.eq (local.get $c) (i32.const 35))) ;; '#'
        (br_if $key_done (i32.eq (local.get $c) (i32.const 59))) ;; ';'
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $klp)
      )
    )

    ;; Trim trailing whitespace from key
    (local.set $key_end (local.get $pos))
    (block $ktrim_done
      (loop $ktrim
        (br_if $ktrim_done (i32.le_u (local.get $key_end) (local.get $key_start)))
        (br_if $ktrim_done
          (i32.eqz (call $is_hspace (i32.load8_u (i32.add (local.get $buf) (i32.sub (local.get $key_end) (i32.const 1)))))))
        (local.set $key_end (i32.sub (local.get $key_end) (i32.const 1)))
        (br $ktrim)
      )
    )

    (if (i32.le_u (local.get $key_end) (local.get $key_start))
      (then (return))
    )

    (local.set $key_hash
      (call $fnv32
        (i32.add (local.get $buf) (local.get $key_start))
        (i32.sub (local.get $key_end) (local.get $key_start))
        (i32.const 1)))

    ;; If no '=' or ':' found, this is a Git bare boolean key (implicit true)
    (if (i32.ge_u (local.get $pos) (local.get $len))
      (then
        (call $emit_span (local.get $key_hash) (i32.const 0) (i32.const 0) (i32.const 3) (i64.const 1))
        (return)
      )
    )
    (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
    (if (i32.or (i32.eq (local.get $c) (i32.const 35)) (i32.eq (local.get $c) (i32.const 59)))
      (then
        (global.set $comment_count (i32.add (global.get $comment_count) (i32.const 1)))
        (call $emit_span (local.get $key_hash) (i32.const 0) (i32.const 0) (i32.const 3) (i64.const 1))
        (return)
      )
    )

    ;; Consume '=' or ':' and leading whitespace before value
    (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
    (block $vws_done
      (loop $vws
        (br_if $vws_done (i32.ge_u (local.get $pos) (local.get $len)))
        (br_if $vws_done (i32.eqz (call $is_hspace (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))))
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $vws)
      )
    )

    ;; Normalize value into pool: handle double quotes, \n \t \" \\ escapes,
    ;; strip unquoted inline #/; comments, and track last non-ws unquoted byte.
    (local.set $val_start (global.get $pool_ptr))
    (local.set $val_len (i32.const 0))
    (local.set $in_quote (i32.const 0))
    (local.set $saw_quote (i32.const 0))
    (local.set $last_non_ws (i32.const 0))

    (block $val_done
      (loop $vlp
        (br_if $val_done (i32.ge_u (local.get $pos) (local.get $len)))
        (local.set $c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))

        ;; Toggle quotes
        (if (i32.eq (local.get $c) (i32.const 34)) ;; '"'
          (then
            (local.set $in_quote (i32.xor (local.get $in_quote) (i32.const 1)))
            (local.set $saw_quote (i32.const 1))
            (local.set $last_non_ws (local.get $val_len))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (br $vlp)
          )
        )

        ;; Inline comment outside quotes
        (if (i32.and
              (i32.eqz (local.get $in_quote))
              (i32.or (i32.eq (local.get $c) (i32.const 35)) (i32.eq (local.get $c) (i32.const 59))))
          (then
            (global.set $comment_count (i32.add (global.get $comment_count) (i32.const 1)))
            (br $val_done)
          )
        )

        ;; Escape sequence inside or outside quotes
        (if (i32.eq (local.get $c) (i32.const 92)) ;; '\'
          (then
            (if (i32.lt_u (i32.add (local.get $pos) (i32.const 1)) (local.get $len))
              (then
                (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
                (local.set $next_c (i32.load8_u (i32.add (local.get $buf) (local.get $pos))))
                (if (i32.eq (local.get $next_c) (i32.const 110)) ;; 'n'
                  (then (local.set $c (i32.const 10)))
                  (else
                    (if (i32.eq (local.get $next_c) (i32.const 116)) ;; 't'
                      (then (local.set $c (i32.const 9)))
                      (else
                        (if (i32.eq (local.get $next_c) (i32.const 98)) ;; 'b'
                          (then (local.set $c (i32.const 8)))
                          (else (local.set $c (local.get $next_c)))
                        )
                      )
                    )
                  )
                )
              )
            )
            (i32.store8 (i32.add (local.get $val_start) (local.get $val_len)) (local.get $c))
            (local.set $val_len (i32.add (local.get $val_len) (i32.const 1)))
            (local.set $last_non_ws (local.get $val_len))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (br $vlp)
          )
        )

        ;; Regular byte
        (i32.store8 (i32.add (local.get $val_start) (local.get $val_len)) (local.get $c))
        (local.set $val_len (i32.add (local.get $val_len) (i32.const 1)))
        (if (i32.or (local.get $in_quote) (i32.eqz (call $is_hspace (local.get $c))))
          (then (local.set $last_non_ws (local.get $val_len)))
        )
        (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
        (br $vlp)
      )
    )

    ;; Trim unquoted trailing whitespace
    (local.set $val_len (local.get $last_non_ws))
    (global.set $pool_ptr (i32.add (local.get $val_start) (local.get $val_len)))

    ;; Classify & parse typed scalar
    (call $parse_typed_scalar (local.get $val_start) (local.get $val_len) (local.get $saw_quote))
    (call $emit_span
      (local.get $key_hash)
      (local.get $val_start)
      (local.get $val_len)
      (global.get $parsed_type)
      (global.get $parsed_val))
  )

  ;; ============================================================
  ;; Main scanner: backslash line-continuation normalizer + line parser
  ;; ============================================================
  (func $tokenize_document
    (local $raw_ptr i32)
    (local $raw_end i32)
    (local $line_buf i32)
    (local $line_len i32)
    (local $c i32)
    (local $next_c i32)

    (global.set $pool_ptr (i32.const 0x0C000))
    (global.set $span_count (i32.const 0))
    (global.set $cur_sec_hash (i32.const 0))
    (global.set $cur_sub_hash (i32.const 0))
    (global.set $line_count (i32.const 0))
    (global.set $cont_count (i32.const 0))
    (global.set $comment_count (i32.const 0))

    (local.set $raw_ptr (i32.const 0x02000))
    (local.set $raw_end (i32.add (i32.const 0x02000) (global.get $raw_len)))
    (local.set $line_buf (i32.const 0x36000))
    (local.set $line_len (i32.const 0))

    (block $eof
      (loop $scan
        (br_if $eof (i32.ge_u (local.get $raw_ptr) (local.get $raw_end)))
        (local.set $c (i32.load8_u (local.get $raw_ptr)))

        ;; Check backslash line continuation: \<LF> or \<CR><LF>
        (if (i32.eq (local.get $c) (i32.const 92)) ;; '\'
          (then
            (if (i32.lt_u (i32.add (local.get $raw_ptr) (i32.const 1)) (local.get $raw_end))
              (then
                (local.set $next_c (i32.load8_u (i32.add (local.get $raw_ptr) (i32.const 1))))
                (if (i32.eq (local.get $next_c) (i32.const 10)) ;; LF
                  (then
                    (local.set $raw_ptr (i32.add (local.get $raw_ptr) (i32.const 2)))
                    (global.set $cont_count (i32.add (global.get $cont_count) (i32.const 1)))
                    (br $scan)
                  )
                )
                (if (i32.and
                      (i32.eq (local.get $next_c) (i32.const 13))
                      (i32.and
                        (i32.lt_u (i32.add (local.get $raw_ptr) (i32.const 2)) (local.get $raw_end))
                        (i32.eq (i32.load8_u (i32.add (local.get $raw_ptr) (i32.const 2))) (i32.const 10))))
                  (then
                    (local.set $raw_ptr (i32.add (local.get $raw_ptr) (i32.const 3)))
                    (global.set $cont_count (i32.add (global.get $cont_count) (i32.const 1)))
                    (br $scan)
                  )
                )
              )
            )
          )
        )

        ;; End of logical line on '\n'
        (if (i32.eq (local.get $c) (i32.const 10))
          (then
            (global.set $line_count (i32.add (global.get $line_count) (i32.const 1)))
            (call $parse_logical_line (local.get $line_buf) (local.get $line_len))
            (local.set $line_len (i32.const 0))
            (local.set $raw_ptr (i32.add (local.get $raw_ptr) (i32.const 1)))
            (br $scan)
          )
        )

        ;; Append to logical line buffer (bounded to 8000 bytes)
        (if (i32.lt_u (local.get $line_len) (i32.const 8000))
          (then
            (i32.store8 (i32.add (local.get $line_buf) (local.get $line_len)) (local.get $c))
            (local.set $line_len (i32.add (local.get $line_len) (i32.const 1)))
          )
        )
        (local.set $raw_ptr (i32.add (local.get $raw_ptr) (i32.const 1)))
        (br $scan)
      )
    )

    ;; Flush final line if non-empty
    (if (i32.gt_u (local.get $line_len) (i32.const 0))
      (then
        (global.set $line_count (i32.add (global.get $line_count) (i32.const 1)))
        (call $parse_logical_line (local.get $line_buf) (local.get $line_len))
      )
    )
  )

  ;; Last-wins section/subsection/key lookup over span table
  ;; Returns scalar_val of the last matching entry, or 0xdeadbeef if not found
  (func $lookup_last (param $sec_h i32) (param $sub_h i32) (param $key_h i32) (result i64)
    (local $i i32)
    (local $base i32)
    (local $found i64)
    (local.set $found (i64.const 0xdeadbeef))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (global.get $span_count)))
        (local.set $base (i32.add (i32.const 0x16000) (i32.shl (local.get $i) (i32.const 5))))
        (if (i32.and
              (i32.eq (i32.load (local.get $base)) (local.get $sec_h))
              (i32.and
                (i32.eq (i32.load (i32.add (local.get $base) (i32.const 4))) (local.get $sub_h))
                (i32.eq (i32.load (i32.add (local.get $base) (i32.const 8))) (local.get $key_h))))
          (then
            (local.set $found
              (i64.xor
                (i64.load (i32.add (local.get $base) (i32.const 24)))
                (i64.shl (i64.extend_i32_u (i32.load (i32.add (local.get $base) (i32.const 20)))) (i64.const 56))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $found)
  )

  ;; SplitMix64 mixing step
  (func $mix64 (param $acc i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.add (i64.xor (local.get $acc) (local.get $v)) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  ;; Exported benchmark: builds multi-dialect corpus, tokenizes across 16 passes,
  ;; runs last-wins queries, and folds all spans + normalized pool + queries into i64 checksum.
  (func (export "benchmark") (result i64)
    (local $pass i32)
    (local $i i32)
    (local $base i32)
    (local $acc i64)

    (call $build_corpus)
    (local.set $acc (i64.const 0x243f6a8885a308d3))

    (local.set $pass (i32.const 0))
    (block $passes_done
      (loop $plp
        (br_if $passes_done (i32.ge_u (local.get $pass) (i32.const 16)))
        (call $tokenize_document)

        ;; Fold document stats
        (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (global.get $span_count))))
        (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (global.get $cont_count))))
        (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (global.get $comment_count))))
        (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (global.get $line_count))))

        ;; Fold all parsed span records
        (local.set $i (i32.const 0))
        (block $sp_done
          (loop $splp
            (br_if $sp_done (i32.ge_u (local.get $i) (global.get $span_count)))
            (local.set $base (i32.add (i32.const 0x16000) (i32.shl (local.get $i) (i32.const 5))))
            (local.set $acc
              (call $mix64
                (local.get $acc)
                (i64.or
                  (i64.extend_i32_u (i32.load (local.get $base)))
                  (i64.shl (i64.extend_i32_u (i32.load (i32.add (local.get $base) (i32.const 4)))) (i64.const 32)))))
            (local.set $acc
              (call $mix64
                (local.get $acc)
                (i64.or
                  (i64.extend_i32_u (i32.load (i32.add (local.get $base) (i32.const 8))))
                  (i64.shl (i64.extend_i32_u (i32.load (i32.add (local.get $base) (i32.const 16)))) (i64.const 32)))))
            (local.set $acc
              (call $mix64
                (local.get $acc)
                (i64.xor
                  (i64.load (i32.add (local.get $base) (i32.const 24)))
                  (i64.extend_i32_u (i32.load (i32.add (local.get $base) (i32.const 20)))))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $splp)
          )
        )

        ;; Run deterministic last-wins config lookups across dialects and overrides
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $lookup_last
              (call $fnv32_cstr (i32.const 0x1A00) (i32.const 1))
              (i32.const 0)
              (call $fnv32_cstr (i32.const 0x1A10) (i32.const 1)))))
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $lookup_last
              (call $fnv32_cstr (i32.const 0x1A00) (i32.const 1))
              (i32.const 0)
              (call $fnv32_cstr (i32.const 0x1A28) (i32.const 1)))))
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $lookup_last
              (call $fnv32_cstr (i32.const 0x1A00) (i32.const 1))
              (i32.const 0)
              (call $fnv32_cstr (i32.const 0x1A38) (i32.const 1)))))
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $lookup_last
              (call $fnv32_cstr (i32.const 0x1A50) (i32.const 1))
              (call $fnv32_cstr (i32.const 0x1A60) (i32.const 0))
              (call $fnv32_cstr (i32.const 0x1A70) (i32.const 1)))))
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $lookup_last
              (call $fnv32_cstr (i32.const 0x1A50) (i32.const 1))
              (call $fnv32_cstr (i32.const 0x1A60) (i32.const 0))
              (call $fnv32_cstr (i32.const 0x1A80) (i32.const 1)))))
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $lookup_last
              (call $fnv32_cstr (i32.const 0x1A90) (i32.const 1))
              (call $fnv32_cstr (i32.const 0x1AA0) (i32.const 0))
              (call $fnv32_cstr (i32.const 0x1AB0) (i32.const 1)))))
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $lookup_last
              (call $fnv32_cstr (i32.const 0x1A90) (i32.const 1))
              (call $fnv32_cstr (i32.const 0x1AA0) (i32.const 0))
              (call $fnv32_cstr (i32.const 0x1AC0) (i32.const 1)))))
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $lookup_last
              (call $fnv32_cstr (i32.const 0x1AD0) (i32.const 1))
              (call $fnv32_cstr (i32.const 0x1AE0) (i32.const 0))
              (call $fnv32_cstr (i32.const 0x1B10) (i32.const 1)))))

        ;; Fold normalized value pool content
        (local.set $acc
          (call $mix64 (local.get $acc)
            (call $fnv64 (i32.const 0x0C000) (i32.sub (global.get $pool_ptr) (i32.const 0x0C000)))))

        (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
        (br $plp)
      )
    )

    (local.get $acc)
  )
)
