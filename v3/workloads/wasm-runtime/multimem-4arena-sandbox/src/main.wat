(module
  ;; ==========================================================================
  ;; multimem-4arena-sandbox
  ;; Handcrafted Wasm 3.0 4-memory capability-isolated sandbox VM:
  ;;   memory 0 ($code)    : read-only bytecode programs & constant S-box tables
  ;;   memory 1 ($heap)    : multi-tenant guest arena (grown 1 -> 2 pages)
  ;;   memory 2 ($cap)     : isolated unforgeable capability descriptor table
  ;;   memory 3 ($scratch) : DMA staging, ARX cipher & audit scratchpad (1 -> 2 pages)
  ;;
  ;; Exercises:
  ;;   - Cross-memory memory.copy across all pairs ($scratch<-$code, $heap<-$code,
  ;;     $scratch<-$heap, $heap<-$scratch, $scratch<-$cap, $cap<-$cap, $heap<-$heap,
  ;;     $scratch<-$scratch)
  ;;   - Per-memory memory.init ($code, $heap, $cap, $scratch)
  ;;   - Per-memory memory.fill, memory.size, memory.grow across all 4 memories
  ;; ==========================================================================

  (memory $code 1 2)
  (memory $heap 1 4)
  (memory $cap 1 2)
  (memory $scratch 1 4)

  ;; --------------------------------------------------------------------------
  ;; Passive data segment 0: Bytecode program (24 instructions * 8 bytes = 192 B)
  ;; Instruction format (8 bytes, little-endian):
  ;;   +0: opcode (u8)
  ;;   +1: cap_a  (u8)
  ;;   +2: cap_b  (u8)
  ;;   +3: imm8   (u8)
  ;;   +4: arg    (u32 LE)
  ;;
  ;; Opcodes:
  ;;   0x01 CAP_DERIVE  (cap_a -> cap_b, rights &= imm8, arg = (new_len<<16)|sub_off)
  ;;   0x02 CODE_LOAD   (cap_a <- $code[arg .. arg+cap.len])
  ;;   0x03 DMA_STAGE   ($scratch[arg..] <- $heap[cap_a])
  ;;   0x04 SCRATCH_ARX (ARX-mix $scratch[arg..] len=imm8*64 bytes)
  ;;   0x05 DMA_COMMIT  ($heap[cap_a] <- $scratch[arg..])
  ;;   0x06 HEAP_XFER   ($heap[cap_b] <- $heap[cap_a])
  ;;   0x07 HEAP_SORT   (Shellsort u32 array inside $heap[cap_a])
  ;;   0x08 HEAP_SCAN   (Prefix-sum & 16-bin histogram over $heap[cap_a])
  ;;   0x09 CAP_REVOKE  (Revoke cap_a)
  ;;   0x0A CAP_AUDIT   (Snapshot $cap -> $scratch[arg..] & verify invariants)
  ;;   0x0B FAULT_PROBE (Attempt access with required rights=imm8, offset=arg)
  ;;   0x00 HALT
  ;;
  ;; Rights bits: 1=READ, 2=WRITE, 4=XFORM, 8=DERIVE, 16=CODE_LOAD (all=31=0x1f)
  ;; --------------------------------------------------------------------------
  (data $prog_seg
    ;; 0: CAP_DERIVE cap 0 -> cap 4, rights &= 0x17 (R|W|X|CODE, no DERIVE), off=0x0100, len=0x0400 (1024 B)
    "\01\00\04\17\00\01\00\04"
    ;; 1: CAP_DERIVE cap 1 -> cap 5, rights &= 0x07 (R|W|X), off=0x0200, len=0x0400
    "\01\01\05\07\00\02\00\04"
    ;; 2: CODE_LOAD  cap 4 <- $code[0x1000] (1024 B template)
    "\02\04\00\00\00\10\00\00"
    ;; 3: DMA_STAGE  $scratch[0x0000] <- $heap[cap 4]
    "\03\04\00\00\00\00\00\00"
    ;; 4: SCRATCH_ARX $scratch[0x0000], len = 16*64 = 1024 B
    "\04\04\00\10\00\00\00\00"
    ;; 5: DMA_COMMIT $heap[cap 5] <- $scratch[0x0000]
    "\05\05\00\00\00\00\00\00"
    ;; 6: HEAP_SORT  Shellsort 256 u32s in cap 5
    "\07\05\00\00\00\00\00\00"
    ;; 7: HEAP_XFER  $heap[cap 2] <- $heap[cap 5]
    "\06\05\02\00\00\00\00\00"
    ;; 8: HEAP_SCAN  Prefix-sum + histogram on cap 2
    "\08\02\00\00\00\00\00\00"
    ;; 9: CAP_DERIVE cap 2 -> cap 6, rights &= 0x01 (READ-ONLY!), off=0x0000, len=0x0200
    "\01\02\06\01\00\00\00\02"
    ;; 10: FAULT_PROBE cap 6 with WRITE right (0x02) -> MUST FAULT!
    "\0b\06\00\02\00\00\00\00"
    ;; 11: FAULT_PROBE cap 4 with DERIVE right (0x08) -> MUST FAULT!
    "\0b\04\00\08\00\00\00\00"
    ;; 12: FAULT_PROBE cap 6 with OOB offset 0x0300 (> len 0x0200) -> MUST FAULT!
    "\0b\06\00\01\00\03\00\00"
    ;; 13: DMA_STAGE  $scratch[0x0400] <- $heap[cap 6] (valid READ)
    "\03\06\00\00\00\04\00\00"
    ;; 14: SCRATCH_ARX $scratch[0x0400], len = 8*64 = 512 B
    "\04\06\00\08\00\04\00\00"
    ;; 15: DMA_COMMIT $heap[cap 3] <- $scratch[0x0400] (cap 3 in Page 1 of $heap!)
    "\05\03\00\00\00\04\00\00"
    ;; 16: HEAP_SORT  Shellsort u32s in cap 3 (Page 1 of $heap!)
    "\07\03\00\00\00\00\00\00"
    ;; 17: HEAP_SCAN  Scan cap 3
    "\08\03\00\00\00\00\00\00"
    ;; 18: CAP_REVOKE cap 5
    "\09\05\00\00\00\00\00\00"
    ;; 19: FAULT_PROBE cap 5 (revoked!) with READ -> MUST FAULT!
    "\0b\05\00\01\00\00\00\00"
    ;; 20: CAP_DERIVE cap 3 -> cap 7, rights &= 0x07, off=0x0100, len=0x0200
    "\01\03\07\07\00\01\00\02"
    ;; 21: HEAP_XFER  $heap[cap 0] <- $heap[cap 7]
    "\06\07\00\00\00\00\00\00"
    ;; 22: CAP_AUDIT  snapshot $cap -> $scratch[0x10000] (Page 1 of $scratch!)
    "\0a\00\00\00\00\00\01\00"
    ;; 23: HALT
    "\00\00\00\00\00\00\00\00"
  )

  ;; Passive data segment 1: 64-byte initial seed for $heap
  (data $heap_seed
    "\47\4c\4f\52\50\5f\53\42\58\5f\56\33\01\02\03\04"
    "\a5\5a\f0\0f\3c\c3\69\96\13\37\c0\de\ba\be\fe\ed"
    "\de\ad\be\ef\ca\fe\ba\be\01\23\45\67\89\ab\cd\ef"
    "\fe\dc\ba\98\76\54\32\10\9e\37\79\b9\7f\4a\7c\15"
  )

  ;; Passive data segment 2: 4 root capability descriptors (4 * 32 = 128 B)
  ;; Cap 0: base=0x01000, len=0x02000, rights=0x1f, gen=1, owner=0
  ;; Cap 1: base=0x04000, len=0x02000, rights=0x1f, gen=1, owner=1
  ;; Cap 2: base=0x08000, len=0x01000, rights=0x1f, gen=1, owner=2
  ;; Cap 3: base=0x10000, len=0x00800, rights=0x1f, gen=1, owner=3 (lives in Page 1 of $heap!)
  (data $cap_seed
    ;; Cap 0
    "\00\10\00\00\00\20\00\00\1f\00\00\00\01\00\00\00"
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    ;; Cap 1
    "\00\40\00\00\00\20\00\00\1f\00\00\00\01\00\00\00"
    "\01\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    ;; Cap 2
    "\00\80\00\00\00\10\00\00\1f\00\00\00\01\00\00\00"
    "\02\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
    ;; Cap 3 (Page 1 of $heap: base=0x10000, len=0x00800)
    "\00\00\01\00\00\08\00\00\1f\00\00\00\01\00\00\00"
    "\03\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00"
  )

  ;; Passive data segment 3: 32-byte ARX key schedule seed for $scratch
  (data $scratch_seed
    "\24\3f\6a\88\85\a3\08\d3\13\19\8a\2e\03\70\73\44"
    "\a4\09\38\22\29\9f\31\d0\08\2e\fa\98\ec\4e\6c\89"
  )

  (global $FNV_OFFSET i64 (i64.const -3750763034362895579))
  (global $FNV_PRIME i64 (i64.const 1099511628211))

  ;; Mutable telemetry counters (reset on every benchmark call)
  (global $fault_count (mut i32) (i32.const 0))
  (global $audit_digest (mut i64) (i64.const 0))
  (global $audit_cursor (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Helpers
  ;; ==========================================================================
  (func $fnv_mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  (func $xorshift32 (param $x i32) (result i32)
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5)))
  )

  ;; Record an audit event into $cap[0x1000..]
  (func $log_audit (param $ev i32) (param $detail i32)
    (local $pos i32)
    (local.set $pos (i32.and (global.get $audit_cursor) (i32.const 1023)))
    (i32.store $cap (i32.add (i32.const 4096) (i32.shl (local.get $pos) (i32.const 3))) (local.get $ev))
    (i32.store $cap (i32.add (i32.const 4100) (i32.shl (local.get $pos) (i32.const 3))) (local.get $detail))
    (global.set $audit_cursor (i32.add (global.get $audit_cursor) (i32.const 1)))
    (global.set $audit_digest
      (call $fnv_mix64 (global.get $audit_digest)
        (i64.or
          (i64.shl (i64.extend_i32_u (local.get $ev)) (i64.const 32))
          (i64.extend_i32_u (local.get $detail)))))
  )

  ;; Validate capability slot $cid has $req_rights, active gen!=0, and $off+$sz <= len
  ;; Returns 1 if valid (and bumps access_cnt), 0 if fault (bumps fault_count)
  (func $cap_check (param $cid i32) (param $req_rights i32) (param $off i32) (param $sz i32) (result i32)
    (local $cptr i32)
    (local $base i32)
    (local $len i32)
    (local $rights i32)
    (local $gen i32)
    (local $heap_bytes i32)

    (if (i32.ge_u (local.get $cid) (i32.const 64))
      (then
        (global.set $fault_count (i32.add (global.get $fault_count) (i32.const 1)))
        (call $log_audit (i32.const 0xF001) (local.get $cid))
        (return (i32.const 0))
      )
    )
    (local.set $cptr (i32.shl (local.get $cid) (i32.const 5)))
    (local.set $base (i32.load $cap offset=0 (local.get $cptr)))
    (local.set $len (i32.load $cap offset=4 (local.get $cptr)))
    (local.set $rights (i32.load $cap offset=8 (local.get $cptr)))
    (local.set $gen (i32.load $cap offset=12 (local.get $cptr)))

    ;; Check active generation
    (if (i32.eqz (local.get $gen))
      (then
        (global.set $fault_count (i32.add (global.get $fault_count) (i32.const 1)))
        (call $log_audit (i32.const 0xF002) (local.get $cid))
        (return (i32.const 0))
      )
    )
    ;; Check rights subset
    (if (i32.ne (i32.and (local.get $rights) (local.get $req_rights)) (local.get $req_rights))
      (then
        (global.set $fault_count (i32.add (global.get $fault_count) (i32.const 1)))
        (call $log_audit (i32.const 0xF003) (i32.or (i32.shl (local.get $cid) (i32.const 8)) (local.get $req_rights)))
        (return (i32.const 0))
      )
    )
    ;; Check bounds within capability and within actual $heap memory size
    (local.set $heap_bytes (i32.shl (memory.size $heap) (i32.const 16)))
    (if (i32.or
          (i32.gt_u (local.get $off) (local.get $len))
          (i32.or
            (i32.gt_u (local.get $sz) (i32.sub (local.get $len) (local.get $off)))
            (i32.gt_u (i32.add (local.get $base) (local.get $len)) (local.get $heap_bytes))))
      (then
        (global.set $fault_count (i32.add (global.get $fault_count) (i32.const 1)))
        (call $log_audit (i32.const 0xF004) (local.get $off))
        (return (i32.const 0))
      )
    )
    ;; Increment access counter in $cap
    (i32.store $cap offset=20 (local.get $cptr)
      (i32.add (i32.load $cap offset=20 (local.get $cptr)) (i32.const 1)))
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Stage 0: Provision all 4 memories (memory.size, memory.grow, memory.fill,
  ;;          and per-memory memory.init)
  ;; ==========================================================================
  (func $provision_4memories (result i64)
    (local $sz_c i32)
    (local $sz_h i32)
    (local $sz_k i32)
    (local $sz_s i32)
    (local $acc i64)
    (local $i i32)
    (local $rng i32)

    ;; Grow $heap from 1 -> 2 pages idempotently
    (if (i32.lt_u (memory.size $heap) (i32.const 2))
      (then (drop (memory.grow $heap (i32.sub (i32.const 2) (memory.size $heap)))))
    )
    ;; Grow $scratch from 1 -> 2 pages idempotently
    (if (i32.lt_u (memory.size $scratch) (i32.const 2))
      (then (drop (memory.grow $scratch (i32.sub (i32.const 2) (memory.size $scratch)))))
    )

    ;; Query memory.size and bounded zero-grow / overflow-grow across ALL 4 memories
    (local.set $sz_c (memory.size $code))
    (local.set $sz_h (memory.size $heap))
    (local.set $sz_k (memory.size $cap))
    (local.set $sz_s (memory.size $scratch))

    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_u (local.get $sz_c))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_u (local.get $sz_h))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_u (local.get $sz_k))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_u (local.get $sz_s))))
    ;; Zero-grow checks on all 4 memories
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_s (memory.grow $code (i32.const 0)))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_s (memory.grow $heap (i32.const 0)))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_s (memory.grow $cap (i32.const 0)))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_s (memory.grow $scratch (i32.const 0)))))
    ;; Overflow-grow checks (exceed max limits -> all return -1)
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_s (memory.grow $code (i32.const 16)))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_s (memory.grow $heap (i32.const 16)))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_s (memory.grow $cap (i32.const 16)))))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (i64.extend_i32_s (memory.grow $scratch (i32.const 16)))))

    ;; Deterministic clear via per-memory memory.fill
    (memory.fill $code (i32.const 0) (i32.const 0) (i32.const 65536))
    (memory.fill $heap (i32.const 0) (i32.const 0) (i32.const 131072))
    (memory.fill $cap (i32.const 0) (i32.const 0) (i32.const 65536))
    (memory.fill $scratch (i32.const 0) (i32.const 0) (i32.const 131072))

    ;; Per-memory memory.init into all 4 memories!
    (memory.init $code $prog_seg (i32.const 0) (i32.const 0) (i32.const 192))
    (memory.init $heap $heap_seed (i32.const 0) (i32.const 0) (i32.const 64))
    (memory.init $cap $cap_seed (i32.const 0) (i32.const 0) (i32.const 128))
    (memory.init $scratch $scratch_seed (i32.const 32768) (i32.const 0) (i32.const 32))

    ;; Synthesize 2 KiB constant template & S-box in $code at 0x1000..0x17FF
    (local.set $rng (i32.const 0x6C6F7270))
    (local.set $i (i32.const 0))
    (loop $gen_code_const
      (local.set $rng (call $xorshift32 (local.get $rng)))
      (i32.store $code (i32.add (i32.const 4096) (local.get $i)) (local.get $rng))
      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (br_if $gen_code_const (i32.lt_u (local.get $i) (i32.const 2048)))
    )

    ;; Reset globals
    (global.set $fault_count (i32.const 0))
    (global.set $audit_digest (global.get $FNV_OFFSET))
    (global.set $audit_cursor (i32.const 0))

    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Kernel: Shellsort u32 array inside $heap[base .. base+len]
  ;; ==========================================================================
  (func $heap_shellsort (param $base i32) (param $byte_len i32)
    (local $n i32)
    (local $gap i32)
    (local $i i32)
    (local $j i32)
    (local $tmp i32)
    (local $prev i32)

    (local.set $n (i32.shr_u (local.get $byte_len) (i32.const 2)))
    (if (i32.le_u (local.get $n) (i32.const 1)) (then (return)))

    (local.set $gap (i32.shr_u (local.get $n) (i32.const 1)))
    (loop $gap_loop
      (local.set $i (local.get $gap))
      (loop $i_loop
        (local.set $tmp (i32.load $heap (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $j (local.get $i))
        (block $done_j
          (loop $j_loop
            (br_if $done_j (i32.lt_u (local.get $j) (local.get $gap)))
            (local.set $prev
              (i32.load $heap
                (i32.add (local.get $base) (i32.shl (i32.sub (local.get $j) (local.get $gap)) (i32.const 2)))))
            (br_if $done_j (i32.le_u (local.get $prev) (local.get $tmp)))
            (i32.store $heap
              (i32.add (local.get $base) (i32.shl (local.get $j) (i32.const 2)))
              (local.get $prev))
            (local.set $j (i32.sub (local.get $j) (local.get $gap)))
            (br $j_loop)
          )
        )
        (i32.store $heap
          (i32.add (local.get $base) (i32.shl (local.get $j) (i32.const 2)))
          (local.get $tmp))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $i_loop (i32.lt_u (local.get $i) (local.get $n)))
      )
      (local.set $gap (i32.shr_u (local.get $gap) (i32.const 1)))
      (br_if $gap_loop (i32.gt_u (local.get $gap) (i32.const 0)))
    )
  )

  ;; ==========================================================================
  ;; Kernel: ARX block transform in $scratch keyed by S-box copied from $code
  ;; ==========================================================================
  (func $scratch_arx_transform (param $off i32) (param $len i32) (param $epoch i32)
    (local $p i32)
    (local $end i32)
    (local $a i32)
    (local $b i32)
    (local $c i32)
    (local $d i32)
    (local $k i32)
    (local $r i32)

    ;; Cross-memory copy: copy 256-byte S-box slice from $code into $scratch[0x8100]
    (memory.copy $scratch $code
      (i32.const 33024)
      (i32.add (i32.const 4096) (i32.shl (i32.and (local.get $epoch) (i32.const 7)) (i32.const 7)))
      (i32.const 256))

    (local.set $p (local.get $off))
    (local.set $end (i32.add (local.get $off) (local.get $len)))
    (loop $blk
      (local.set $a (i32.load $scratch offset=0 (local.get $p)))
      (local.set $b (i32.load $scratch offset=4 (local.get $p)))
      (local.set $c (i32.load $scratch offset=8 (local.get $p)))
      (local.set $d (i32.load $scratch offset=12 (local.get $p)))
      (local.set $k (i32.load $scratch (i32.add (i32.const 33024) (i32.and (local.get $p) (i32.const 252)))))

      (local.set $r (i32.const 0))
      (loop $arx_rnd
        (local.set $a (i32.add (local.get $a) (i32.xor (local.get $b) (local.get $k))))
        (local.set $d (i32.rotl (i32.xor (local.get $d) (local.get $a)) (i32.const 16)))
        (local.set $c (i32.add (local.get $c) (local.get $d)))
        (local.set $b (i32.rotl (i32.xor (local.get $b) (local.get $c)) (i32.const 12)))
        (local.set $a (i32.add (local.get $a) (local.get $b)))
        (local.set $d (i32.rotl (i32.xor (local.get $d) (local.get $a)) (i32.const 8)))
        (local.set $c (i32.add (local.get $c) (local.get $d)))
        (local.set $b (i32.rotl (i32.xor (local.get $b) (local.get $c)) (i32.const 7)))
        (local.set $k (i32.add (local.get $k) (i32.const 0x9e3779b9)))
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br_if $arx_rnd (i32.lt_u (local.get $r) (i32.const 4)))
      )

      (i32.store $scratch offset=0 (local.get $p) (local.get $a))
      (i32.store $scratch offset=4 (local.get $p) (local.get $b))
      (i32.store $scratch offset=8 (local.get $p) (local.get $c))
      (i32.store $scratch offset=12 (local.get $p) (local.get $d))

      (local.set $p (i32.add (local.get $p) (i32.const 16)))
      (br_if $blk (i32.lt_u (local.get $p) (local.get $end)))
    )

    ;; Intra-scratch overlapping shift verification copy (128 B window)
    (memory.copy $scratch $scratch (i32.const 73728) (local.get $off) (i32.const 128))
    (memory.copy $scratch $scratch (i32.const 73744) (i32.const 73728) (i32.const 128))
  )

  ;; ==========================================================================
  ;; Kernel: Prefix-sum & 16-bin histogram over $heap[base..base+len]
  ;; ==========================================================================
  (func $heap_scan_histogram (param $cid i32) (param $base i32) (param $len i32) (result i64)
    (local $i i32)
    (local $v i32)
    (local $prefix i64)
    (local $bin i32)
    (local $h i64)
    (local $cptr i32)

    ;; Zero 16-bin histogram in $scratch[0x12000..0x1203F]
    (memory.fill $scratch (i32.const 73728) (i32.const 0) (i32.const 64))

    (local.set $prefix (i64.const 0))
    (local.set $h (global.get $FNV_OFFSET))
    (local.set $i (i32.const 0))
    (loop $scan
      (local.set $v (i32.load $heap (i32.add (local.get $base) (local.get $i))))
      (local.set $prefix (i64.add (local.get $prefix) (i64.extend_i32_u (local.get $v))))
      (local.set $bin (i32.and (i32.shr_u (local.get $v) (i32.const 28)) (i32.const 15)))
      (i32.store $scratch
        (i32.add (i32.const 73728) (i32.shl (local.get $bin) (i32.const 2)))
        (i32.add
          (i32.load $scratch (i32.add (i32.const 73728) (i32.shl (local.get $bin) (i32.const 2))))
          (i32.const 1)))
      (local.set $h (call $fnv_mix64 (local.get $h) (local.get $prefix)))
      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (br_if $scan (i32.lt_u (local.get $i) (local.get $len)))
    )

    ;; Fold histogram bins from $scratch
    (local.set $i (i32.const 0))
    (loop $fold_bins
      (local.set $h
        (call $fnv_mix64 (local.get $h)
          (i64.extend_i32_u (i32.load $scratch (i32.add (i32.const 73728) (i32.shl (local.get $i) (i32.const 2)))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $fold_bins (i32.lt_u (local.get $i) (i32.const 16)))
    )

    ;; Store running digest back into $cap descriptor
    (local.set $cptr (i32.shl (local.get $cid) (i32.const 5)))
    (i64.store $cap offset=24 (local.get $cptr) (local.get $h))
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Bytecode VM Executor reading instructions from $code (memory 0)
  ;; ==========================================================================
  (func $run_sandbox_epoch (param $epoch i32) (result i64)
    (local $pc i32)
    (local $op i32)
    (local $ca i32)
    (local $cb i32)
    (local $imm i32)
    (local $arg i32)
    (local $pa i32)
    (local $pb i32)
    (local $base_a i32)
    (local $len_a i32)
    (local $base_b i32)
    (local $len_b i32)
    (local $sub_off i32)
    (local $new_len i32)
    (local $copy_len i32)
    (local $acc i64)
    (local $i i32)

    ;; Re-initialize root capabilities from passive segment each epoch (keep audit log)
    (memory.fill $cap (i32.const 0) (i32.const 0) (i32.const 2048))
    (memory.init $cap $cap_seed (i32.const 0) (i32.const 0) (i32.const 128))

    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $pc (i32.const 0))

    (block $halt
      (loop $exec
        (local.set $op (i32.load8_u $code offset=0 (local.get $pc)))
        (local.set $ca (i32.load8_u $code offset=1 (local.get $pc)))
        (local.set $cb (i32.load8_u $code offset=2 (local.get $pc)))
        (local.set $imm (i32.load8_u $code offset=3 (local.get $pc)))
        (local.set $arg (i32.load $code offset=4 (local.get $pc)))
        (local.set $pc (i32.add (local.get $pc) (i32.const 8)))

        (br_if $halt (i32.eqz (local.get $op)))

        (local.set $pa (i32.shl (local.get $ca) (i32.const 5)))
        (local.set $pb (i32.shl (local.get $cb) (i32.const 5)))

        ;; 0x01: OP_CAP_DERIVE
        (if (i32.eq (local.get $op) (i32.const 1))
          (then
            (local.set $sub_off (i32.and (local.get $arg) (i32.const 65535)))
            (local.set $new_len (i32.shr_u (local.get $arg) (i32.const 16)))
            ;; Require DERIVE right (0x08) and valid sub-range inside cap_a
            (if (call $cap_check (local.get $ca) (i32.const 8) (local.get $sub_off) (local.get $new_len))
              (then
                ;; Clone parent capability descriptor inside $cap via memory.copy $cap $cap
                (memory.copy $cap $cap (local.get $pb) (local.get $pa) (i32.const 32))
                ;; Narrow bounds & monotonically attenuate rights
                (i32.store $cap offset=0 (local.get $pb)
                  (i32.add (i32.load $cap offset=0 (local.get $pa)) (local.get $sub_off)))
                (i32.store $cap offset=4 (local.get $pb) (local.get $new_len))
                (i32.store $cap offset=8 (local.get $pb)
                  (i32.and (i32.load $cap offset=8 (local.get $pa)) (local.get $imm)))
                (i32.store $cap offset=12 (local.get $pb)
                  (i32.add (i32.load $cap offset=12 (local.get $pa)) (i32.const 1)))
                (call $log_audit (i32.const 1) (i32.or (i32.shl (local.get $ca) (i32.const 8)) (local.get $cb)))
              )
            )
            (br $exec)
          )
        )

        ;; 0x02: OP_CODE_LOAD ($heap[cap_a] <- $code[arg + epoch*64])
        (if (i32.eq (local.get $op) (i32.const 2))
          (then
            (local.set $len_a (i32.load $cap offset=4 (local.get $pa)))
            ;; Require WRITE (2) | CODE_LOAD (16) = 18
            (if (call $cap_check (local.get $ca) (i32.const 18) (i32.const 0) (local.get $len_a))
              (then
                (local.set $base_a (i32.load $cap offset=0 (local.get $pa)))
                (memory.copy $heap $code
                  (local.get $base_a)
                  (i32.add (local.get $arg) (i32.shl (i32.and (local.get $epoch) (i32.const 7)) (i32.const 6)))
                  (local.get $len_a))
                (call $log_audit (i32.const 2) (local.get $len_a))
              )
            )
            (br $exec)
          )
        )

        ;; 0x03: OP_DMA_STAGE ($scratch[arg..] <- $heap[cap_a])
        (if (i32.eq (local.get $op) (i32.const 3))
          (then
            (local.set $len_a (i32.load $cap offset=4 (local.get $pa)))
            (if (call $cap_check (local.get $ca) (i32.const 1) (i32.const 0) (local.get $len_a))
              (then
                (local.set $base_a (i32.load $cap offset=0 (local.get $pa)))
                (memory.copy $scratch $heap (local.get $arg) (local.get $base_a) (local.get $len_a))
                (call $log_audit (i32.const 3) (local.get $arg))
              )
            )
            (br $exec)
          )
        )

        ;; 0x04: OP_SCRATCH_ARX
        (if (i32.eq (local.get $op) (i32.const 4))
          (then
            (call $scratch_arx_transform
              (local.get $arg)
              (i32.shl (local.get $imm) (i32.const 6))
              (local.get $epoch))
            (call $log_audit (i32.const 4) (local.get $imm))
            (br $exec)
          )
        )

        ;; 0x05: OP_DMA_COMMIT ($heap[cap_a] <- $scratch[arg..])
        (if (i32.eq (local.get $op) (i32.const 5))
          (then
            (local.set $len_a (i32.load $cap offset=4 (local.get $pa)))
            (if (call $cap_check (local.get $ca) (i32.const 2) (i32.const 0) (local.get $len_a))
              (then
                (local.set $base_a (i32.load $cap offset=0 (local.get $pa)))
                (memory.copy $heap $scratch (local.get $base_a) (local.get $arg) (local.get $len_a))
                (call $log_audit (i32.const 5) (local.get $base_a))
              )
            )
            (br $exec)
          )
        )

        ;; 0x06: OP_HEAP_XFER ($heap[cap_b] <- $heap[cap_a])
        (if (i32.eq (local.get $op) (i32.const 6))
          (then
            (local.set $len_a (i32.load $cap offset=4 (local.get $pa)))
            (local.set $len_b (i32.load $cap offset=4 (local.get $pb)))
            (local.set $copy_len
              (select (local.get $len_a) (local.get $len_b) (i32.le_u (local.get $len_a) (local.get $len_b))))
            (if (i32.and
                  (call $cap_check (local.get $ca) (i32.const 1) (i32.const 0) (local.get $copy_len))
                  (call $cap_check (local.get $cb) (i32.const 2) (i32.const 0) (local.get $copy_len)))
              (then
                (local.set $base_a (i32.load $cap offset=0 (local.get $pa)))
                (local.set $base_b (i32.load $cap offset=0 (local.get $pb)))
                (memory.copy $heap $heap (local.get $base_b) (local.get $base_a) (local.get $copy_len))
                (call $log_audit (i32.const 6) (local.get $copy_len))
              )
            )
            (br $exec)
          )
        )

        ;; 0x07: OP_HEAP_SORT
        (if (i32.eq (local.get $op) (i32.const 7))
          (then
            (local.set $len_a (i32.load $cap offset=4 (local.get $pa)))
            (if (call $cap_check (local.get $ca) (i32.const 3) (i32.const 0) (local.get $len_a))
              (then
                (call $heap_shellsort (i32.load $cap offset=0 (local.get $pa)) (local.get $len_a))
                (call $log_audit (i32.const 7) (local.get $len_a))
              )
            )
            (br $exec)
          )
        )

        ;; 0x08: OP_HEAP_SCAN
        (if (i32.eq (local.get $op) (i32.const 8))
          (then
            (local.set $len_a (i32.load $cap offset=4 (local.get $pa)))
            (if (call $cap_check (local.get $ca) (i32.const 1) (i32.const 0) (local.get $len_a))
              (then
                (local.set $acc
                  (call $fnv_mix64 (local.get $acc)
                    (call $heap_scan_histogram (local.get $ca) (i32.load $cap offset=0 (local.get $pa)) (local.get $len_a))))
              )
            )
            (br $exec)
          )
        )

        ;; 0x09: OP_CAP_REVOKE
        (if (i32.eq (local.get $op) (i32.const 9))
          (then
            (i32.store $cap offset=12 (local.get $pa) (i32.const 0))
            (call $log_audit (i32.const 9) (local.get $ca))
            (br $exec)
          )
        )

        ;; 0x0A: OP_CAP_AUDIT (snapshot $cap -> $scratch[arg..] via memory.copy $scratch $cap)
        (if (i32.eq (local.get $op) (i32.const 10))
          (then
            (memory.copy $scratch $cap (local.get $arg) (i32.const 0) (i32.const 256))
            (local.set $i (i32.const 0))
            (loop $aud_loop
              (local.set $acc
                (call $fnv_mix64 (local.get $acc)
                  (i64.load $scratch (i32.add (local.get $arg) (local.get $i)))))
              (local.set $i (i32.add (local.get $i) (i32.const 8)))
              (br_if $aud_loop (i32.lt_u (local.get $i) (i32.const 256)))
            )
            (br $exec)
          )
        )

        ;; 0x0B: OP_FAULT_PROBE
        (if (i32.eq (local.get $op) (i32.const 11))
          (then
            (drop (call $cap_check (local.get $ca) (local.get $imm) (local.get $arg) (i32.const 64)))
            (br $exec)
          )
        )

        (br $exec)
      )
    )

    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (pure, idempotent, zero imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $epoch i32)
    (local $i i32)

    (local.set $h (call $provision_4memories))

    ;; Run 12 sandbox epochs across all 4 memories
    (local.set $epoch (i32.const 0))
    (loop $epochs
      (local.set $h (call $fnv_mix64 (local.get $h) (call $run_sandbox_epoch (local.get $epoch))))
      (local.set $epoch (i32.add (local.get $epoch) (i32.const 1)))
      (br_if $epochs (i32.lt_u (local.get $epoch) (i32.const 12)))
    )

    ;; Final cross-memory digest over $heap Page 0 + Page 1 + $scratch + $cap audit log
    (local.set $i (i32.const 0))
    (loop $final_fold
      (local.set $h
        (call $fnv_mix64 (local.get $h)
          (i64.xor
            (i64.load $heap (i32.add (i32.const 4096) (local.get $i)))
            (i64.load $heap (i32.add (i32.const 65536) (local.get $i))))))
      (local.set $h
        (call $fnv_mix64 (local.get $h)
          (i64.xor
            (i64.load $scratch (local.get $i))
            (i64.load $cap (i32.add (i32.const 4096) (local.get $i))))))
      (local.set $i (i32.add (local.get $i) (i32.const 8)))
      (br_if $final_fold (i32.lt_u (local.get $i) (i32.const 2048)))
    )

    (local.set $h (call $fnv_mix64 (local.get $h) (i64.extend_i32_u (global.get $fault_count))))
    (call $fnv_mix64 (local.get $h) (global.get $audit_digest))
  )
)
