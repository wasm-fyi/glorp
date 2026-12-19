(module
  ;; ==========================================================================
  ;; Recursive SHA-256 Merkle Inclusion-Proof Verifier via Wasm 3.0 return_call
  ;; Wasm 3.0 Features: tail-call, branch-hinting
  ;;
  ;; Implements FIPS 180-4 SHA-256 (verified against NIST "abc" test vector),
  ;; RFC 6962 domain-separated binary Merkle tree construction (0x00 leaves,
  ;; 0x01 internal nodes) for 1024 leaves (depth 10), proof extraction, and
  ;; zero-stack mutual tail-call (`return_call`) inclusion-proof verification
  ;; over both standard 10-level trees and deep 64-level sparse Merkle paths.
  ;; ==========================================================================

  (memory (export "memory") 4)

  ;; Memory layout:
  ;;   0x0000..0x00FF : SHA-256 round constants K[0..63] (256 bytes)
  ;;   0x0100..0x011F : SHA-256 initial hash values H0[0..7] (32 bytes)
  ;;   0x0120..0x013F : NIST SHA-256("abc") expected digest (32 bytes)
  ;;   0x0140..0x014F : "abc" test vector input
  ;;   0x0200..0x02FF : SHA-256 W[0..63] message schedule scratch (256 bytes)
  ;;   0x0300..0x037F : SHA-256 64-byte block buffer & hash state H[0..7]
  ;;   0x0400..0x04FF : Domain-separated node staging (0x00||leaf or 0x01||L||R)
  ;;   0x0500..0x057F : Current running hash buffer (32 B) & temp digest (32 B)
  ;;   0x0600..0x0FFF : Merkle authentication proof sibling array (up to 64 x 32 B = 2048 B)
  ;;   0x1000..0x8FFF : 1024 raw 32-byte leaves (32 KiB)
  ;;   0x10000..0x1FFFF: Heap-indexed binary Merkle tree nodes[1..2047] x 32 B (64 KiB)

  ;; SHA-256 round constants K[0..63] (stored as little-endian u32 words)
  (data (i32.const 0)
    "\98\2f\8a\42\91\44\37\71\cf\fb\c0\b5\a5\db\b5\e9"
    "\5b\c2\56\39\f1\11\f1\59\a4\82\3f\92\d5\5e\1c\ab"
    "\98\aa\07\d8\01\5b\83\12\be\85\31\24\c3\7d\0c\55"
    "\74\5d\be\72\fe\b1\de\80\a7\06\dc\9b\74\f1\9b\c1"
    "\c1\69\9b\e4\86\47\be\ef\c6\9d\c1\0f\cc\a1\0c\24"
    "\6f\2c\e9\2d\aa\84\74\4a\dc\a9\b0\5c\da\88\f9\76"
    "\52\51\3e\98\6d\c6\31\a8\c8\27\03\b0\c7\7f\59\bf"
    "\f3\0b\e0\c6\47\91\a7\d5\51\63\ca\06\67\29\29\14"
    "\85\0a\b7\27\38\21\1b\2e\fc\6d\2c\4d\13\0d\38\53"
    "\54\73\0a\65\bb\0a\6a\76\2e\c9\c2\81\85\2c\72\92"
    "\a1\e8\bf\a2\4b\66\1a\a8\70\8b\4b\c2\a3\51\6c\c7"
    "\19\e8\92\d1\24\06\99\d6\85\35\0e\f4\70\a0\6a\10"
    "\16\c1\a4\19\08\6c\37\1e\4c\77\48\27\b5\bc\b0\34"
    "\b3\0c\1c\39\4a\aa\d8\4e\4f\ca\9c\5b\f3\6f\2e\68"
    "\ee\82\8f\74\6f\63\a5\78\14\78\c8\84\08\02\c7\8c"
    "\fa\ff\be\90\eb\6c\50\a4\f7\a3\f9\be\f2\78\71\c6"
  )

  ;; SHA-256 initial hash values H0[0..7] (little-endian u32 words)
  (data (i32.const 256)
    "\67\e6\09\6a\85\ae\67\bb\72\f3\6e\3c\3a\f5\4f\a5"
    "\7f\52\0e\51\8c\68\05\9b\ab\d9\83\1f\19\cd\e0\5b"
  )

  ;; Expected FIPS 180-4 SHA-256("abc") digest (32 raw bytes) at 0x0120 (288)
  (data (i32.const 288)
    "\ba\78\16\bf\8f\01\cf\ea\41\41\40\de\5d\ae\22\23"
    "\b0\03\61\a3\96\17\7a\9c\b4\10\ff\61\f2\00\15\ad"
  )

  ;; "abc" input at 0x0140 (320)
  (data (i32.const 320) "abc")

  ;; ==========================================================================
  ;; Big-endian u32 load / store helpers
  ;; ==========================================================================
  (func $load_be32 (param $ptr i32) (result i32)
    (i32.or
      (i32.or
        (i32.shl (i32.load8_u (local.get $ptr)) (i32.const 24))
        (i32.shl (i32.load8_u (i32.add (local.get $ptr) (i32.const 1))) (i32.const 16)))
      (i32.or
        (i32.shl (i32.load8_u (i32.add (local.get $ptr) (i32.const 2))) (i32.const 8))
        (i32.load8_u (i32.add (local.get $ptr) (i32.const 3)))))
  )

  (func $store_be32 (param $ptr i32) (param $val i32)
    (i32.store8 (local.get $ptr) (i32.shr_u (local.get $val) (i32.const 24)))
    (i32.store8 (i32.add (local.get $ptr) (i32.const 1)) (i32.shr_u (local.get $val) (i32.const 16)))
    (i32.store8 (i32.add (local.get $ptr) (i32.const 2)) (i32.shr_u (local.get $val) (i32.const 8)))
    (i32.store8 (i32.add (local.get $ptr) (i32.const 3)) (local.get $val))
  )

  ;; ==========================================================================
  ;; SHA-256 Compression Function on 64-byte block at $blk_ptr, updating state at 0x0340 (832)
  ;; ==========================================================================
  (func $sha256_compress (param $blk_ptr i32)
    (local $i i32)
    (local $a i32) (local $b i32) (local $c i32) (local $d i32)
    (local $e i32) (local $f i32) (local $g i32) (local $h i32)
    (local $w i32) (local $s0 i32) (local $s1 i32)
    (local $t1 i32) (local $t2 i32)

    ;; Load first 16 words W[0..15] into 0x0200 (512)
    (local.set $i (i32.const 0))
    (loop $load_w
      (i32.store
        (i32.add (i32.const 512) (i32.shl (local.get $i) (i32.const 2)))
        (call $load_be32 (i32.add (local.get $blk_ptr) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $load_w (i32.lt_u (local.get $i) (i32.const 16)))
    )

    ;; Extend message schedule W[16..63]
    (local.set $i (i32.const 16))
    (loop $extend_w
      (local.set $w (i32.load (i32.add (i32.const 512) (i32.shl (i32.sub (local.get $i) (i32.const 15)) (i32.const 2)))))
      (local.set $s0
        (i32.xor
          (i32.xor (i32.rotr (local.get $w) (i32.const 7)) (i32.rotr (local.get $w) (i32.const 18)))
          (i32.shr_u (local.get $w) (i32.const 3))))

      (local.set $w (i32.load (i32.add (i32.const 512) (i32.shl (i32.sub (local.get $i) (i32.const 2)) (i32.const 2)))))
      (local.set $s1
        (i32.xor
          (i32.xor (i32.rotr (local.get $w) (i32.const 17)) (i32.rotr (local.get $w) (i32.const 19)))
          (i32.shr_u (local.get $w) (i32.const 10))))

      (i32.store
        (i32.add (i32.const 512) (i32.shl (local.get $i) (i32.const 2)))
        (i32.add
          (i32.add
            (i32.load (i32.add (i32.const 512) (i32.shl (i32.sub (local.get $i) (i32.const 16)) (i32.const 2))))
            (local.get $s0))
          (i32.add
            (i32.load (i32.add (i32.const 512) (i32.shl (i32.sub (local.get $i) (i32.const 7)) (i32.const 2))))
            (local.get $s1))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $extend_w (i32.lt_u (local.get $i) (i32.const 64)))
    )

    ;; Load working registers a..h from state 0x0340 (832)
    (local.set $a (i32.load (i32.const 832)))
    (local.set $b (i32.load (i32.const 836)))
    (local.set $c (i32.load (i32.const 840)))
    (local.set $d (i32.load (i32.const 844)))
    (local.set $e (i32.load (i32.const 848)))
    (local.set $f (i32.load (i32.const 852)))
    (local.set $g (i32.load (i32.const 856)))
    (local.set $h (i32.load (i32.const 860)))

    ;; 64 SHA-256 compression rounds
    (local.set $i (i32.const 0))
    (loop $rounds
      (local.set $s1
        (i32.xor
          (i32.xor (i32.rotr (local.get $e) (i32.const 6)) (i32.rotr (local.get $e) (i32.const 11)))
          (i32.rotr (local.get $e) (i32.const 25))))
      (local.set $t1
        (i32.add
          (i32.add (local.get $h) (local.get $s1))
          (i32.add
            (i32.xor
              (i32.and (local.get $e) (local.get $f))
              (i32.and (i32.xor (local.get $e) (i32.const -1)) (local.get $g)))
            (i32.add
              (i32.load (i32.shl (local.get $i) (i32.const 2)))
              (i32.load (i32.add (i32.const 512) (i32.shl (local.get $i) (i32.const 2))))))))

      (local.set $s0
        (i32.xor
          (i32.xor (i32.rotr (local.get $a) (i32.const 2)) (i32.rotr (local.get $a) (i32.const 13)))
          (i32.rotr (local.get $a) (i32.const 22))))
      (local.set $t2
        (i32.add
          (local.get $s0)
          (i32.xor
            (i32.xor (i32.and (local.get $a) (local.get $b)) (i32.and (local.get $a) (local.get $c)))
            (i32.and (local.get $b) (local.get $c)))))

      (local.set $h (local.get $g))
      (local.set $g (local.get $f))
      (local.set $f (local.get $e))
      (local.set $e (i32.add (local.get $d) (local.get $t1)))
      (local.set $d (local.get $c))
      (local.set $c (local.get $b))
      (local.set $b (local.get $a))
      (local.set $a (i32.add (local.get $t1) (local.get $t2)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $rounds (i32.lt_u (local.get $i) (i32.const 64)))
    )

    ;; Accumulate into state 0x0340 (832)
    (i32.store (i32.const 832) (i32.add (i32.load (i32.const 832)) (local.get $a)))
    (i32.store (i32.const 836) (i32.add (i32.load (i32.const 836)) (local.get $b)))
    (i32.store (i32.const 840) (i32.add (i32.load (i32.const 840)) (local.get $c)))
    (i32.store (i32.const 844) (i32.add (i32.load (i32.const 844)) (local.get $d)))
    (i32.store (i32.const 848) (i32.add (i32.load (i32.const 848)) (local.get $e)))
    (i32.store (i32.const 852) (i32.add (i32.load (i32.const 852)) (local.get $f)))
    (i32.store (i32.const 856) (i32.add (i32.load (i32.const 856)) (local.get $g)))
    (i32.store (i32.const 860) (i32.add (i32.load (i32.const 860)) (local.get $h)))
  )

  ;; ==========================================================================
  ;; Full FIPS 180-4 SHA-256 over arbitrary message length (in bytes)
  ;; ==========================================================================
  (func $sha256 (param $msg_ptr i32) (param $len i32) (param $out_ptr i32)
    (local $pos i32)
    (local $rem i32)
    (local $i i32)
    (local $bit_len i64)

    ;; Copy H0 (256..287) -> state (832..863)
    (i64.store (i32.const 832) (i64.load (i32.const 256)))
    (i64.store (i32.const 840) (i64.load (i32.const 264)))
    (i64.store (i32.const 848) (i64.load (i32.const 272)))
    (i64.store (i32.const 856) (i64.load (i32.const 280)))

    ;; Process full 64-byte blocks
    (local.set $pos (i32.const 0))
    (block $full_done
      (loop $full_loop
        (@metadata.code.branch_hint "\00")
        (br_if $full_done (i32.lt_u (i32.sub (local.get $len) (local.get $pos)) (i32.const 64)))
        (call $sha256_compress (i32.add (local.get $msg_ptr) (local.get $pos)))
        (local.set $pos (i32.add (local.get $pos) (i32.const 64)))
        (@metadata.code.branch_hint "\01")
        (br $full_loop)
      )
    )

    ;; Zero staging block at 0x0300 (768..831)
    (local.set $i (i32.const 0))
    (loop $zero_blk
      (i64.store (i32.add (i32.const 768) (local.get $i)) (i64.const 0))
      (local.set $i (i32.add (local.get $i) (i32.const 8)))
      (@metadata.code.branch_hint "\01")
      (br_if $zero_blk (i32.lt_u (local.get $i) (i32.const 64)))
    )

    ;; Copy remaining bytes into staging block 0x0300 (768)
    (local.set $rem (i32.sub (local.get $len) (local.get $pos)))
    (local.set $i (i32.const 0))
    (block $copy_done
      (loop $copy_rem
        (@metadata.code.branch_hint "\00")
        (br_if $copy_done (i32.ge_u (local.get $i) (local.get $rem)))
        (i32.store8 (i32.add (i32.const 768) (local.get $i))
          (i32.load8_u (i32.add (local.get $msg_ptr) (i32.add (local.get $pos) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $copy_rem)
      )
    )
    ;; Append 0x80 padding byte
    (i32.store8 (i32.add (i32.const 768) (local.get $rem)) (i32.const 0x80))

    ;; If rem >= 56, compress this block and zero a final length block
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $rem) (i32.const 56))
      (then
        (call $sha256_compress (i32.const 768))
        (local.set $i (i32.const 0))
        (loop $zero_blk2
          (i64.store (i32.add (i32.const 768) (local.get $i)) (i64.const 0))
          (local.set $i (i32.add (local.get $i) (i32.const 8)))
          (@metadata.code.branch_hint "\01")
          (br_if $zero_blk2 (i32.lt_u (local.get $i) (i32.const 64)))
        )
      )
    )

    ;; Store 64-bit big-endian bit length at bytes 56..63 (824..831)
    (local.set $bit_len (i64.shl (i64.extend_i32_u (local.get $len)) (i64.const 3)))
    (call $store_be32 (i32.const 824) (i32.wrap_i64 (i64.shr_u (local.get $bit_len) (i64.const 32))))
    (call $store_be32 (i32.const 828) (i32.wrap_i64 (local.get $bit_len)))
    (call $sha256_compress (i32.const 768))

    ;; Emit 32-byte digest in big-endian
    (local.set $i (i32.const 0))
    (loop $emit
      (call $store_be32
        (i32.add (local.get $out_ptr) (i32.shl (local.get $i) (i32.const 2)))
        (i32.load (i32.add (i32.const 832) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $emit (i32.lt_u (local.get $i) (i32.const 8)))
    )
  )

  ;; ==========================================================================
  ;; 32-byte copy and constant-time equality helpers
  ;; ==========================================================================
  (func $copy32 (param $dst i32) (param $src i32)
    (i64.store (local.get $dst) (i64.load (local.get $src)))
    (i64.store (i32.add (local.get $dst) (i32.const 8))  (i64.load (i32.add (local.get $src) (i32.const 8))))
    (i64.store (i32.add (local.get $dst) (i32.const 16)) (i64.load (i32.add (local.get $src) (i32.const 16))))
    (i64.store (i32.add (local.get $dst) (i32.const 24)) (i64.load (i32.add (local.get $src) (i32.const 24))))
  )

  (func $eq32 (param $a i32) (param $b i32) (result i32)
    (local $diff i64)
    (local.set $diff
      (i64.or
        (i64.or
          (i64.xor (i64.load (local.get $a)) (i64.load (local.get $b)))
          (i64.xor (i64.load (i32.add (local.get $a) (i32.const 8)))
                   (i64.load (i32.add (local.get $b) (i32.const 8)))))
        (i64.or
          (i64.xor (i64.load (i32.add (local.get $a) (i32.const 16)))
                   (i64.load (i32.add (local.get $b) (i32.const 16))))
          (i64.xor (i64.load (i32.add (local.get $a) (i32.const 24)))
                   (i64.load (i32.add (local.get $b) (i32.const 24)))))))
    (i64.eqz (local.get $diff))
  )

  ;; ==========================================================================
  ;; RFC 6962 Domain-Separated Merkle Hash Helpers
  ;;   Leaf:     SHA256(0x00 || data[32])
  ;;   Internal: SHA256(0x01 || left[32] || right[32])
  ;; ==========================================================================
  (func $hash_leaf (param $leaf_ptr i32) (param $out_ptr i32)
    (i32.store8 (i32.const 1024) (i32.const 0x00))
    (call $copy32 (i32.const 1025) (local.get $leaf_ptr))
    (call $sha256 (i32.const 1024) (i32.const 33) (local.get $out_ptr))
  )

  (func $hash_node (param $left_ptr i32) (param $right_ptr i32) (param $out_ptr i32)
    (i32.store8 (i32.const 1024) (i32.const 0x01))
    (call $copy32 (i32.const 1025) (local.get $left_ptr))
    (call $copy32 (i32.const 1057) (local.get $right_ptr))
    (call $sha256 (i32.const 1024) (i32.const 65) (local.get $out_ptr))
  )

  ;; ==========================================================================
  ;; Zero-Stack Tail-Call Recursive Merkle Tree Construction (`return_call`)
  ;; Builds nodes[idx] down to nodes[1] in heap layout at 0x10000 (65536).
  ;; ==========================================================================
  (func $build_tree_tail (param $idx i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $idx))
      (then (return))
    )
    (call $hash_node
      (i32.add (i32.const 65536) (i32.shl (i32.shl (local.get $idx) (i32.const 1)) (i32.const 5)))
      (i32.add (i32.const 65536) (i32.shl (i32.or (i32.shl (local.get $idx) (i32.const 1)) (i32.const 1)) (i32.const 5)))
      (i32.add (i32.const 65536) (i32.shl (local.get $idx) (i32.const 5)))
    )
    (return_call $build_tree_tail (i32.sub (local.get $idx) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Zero-Stack Tail-Call Proof Extractor (`return_call`)
  ;; Extracts sibling authentication path from heap-indexed tree into proof_ptr.
  ;; ==========================================================================
  (func $extract_proof_tail (param $node_idx i32) (param $depth i32) (param $max_depth i32) (param $proof_ptr i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $depth) (local.get $max_depth))
      (then (return))
    )
    ;; Sibling index is node_idx ^ 1
    (call $copy32
      (i32.add (local.get $proof_ptr) (i32.shl (local.get $depth) (i32.const 5)))
      (i32.add (i32.const 65536) (i32.shl (i32.xor (local.get $node_idx) (i32.const 1)) (i32.const 5)))
    )
    (return_call $extract_proof_tail
      (i32.shr_u (local.get $node_idx) (i32.const 1))
      (i32.add (local.get $depth) (i32.const 1))
      (local.get $max_depth)
      (local.get $proof_ptr)
    )
  )

  ;; ==========================================================================
  ;; Mutual Tail-Call Recursive Inclusion-Proof Verifier (`return_call`)
  ;; Dispatches left-child vs right-child sibling-pair hashing via zero-stack
  ;; mutual tail calls ($verify_path_step <-> $verify_as_left / $verify_as_right)
  ;; so even aggressive -O3 optimization preserves genuine Wasm 3.0 return_call.
  ;; ==========================================================================
  (func $verify_as_left
    (param $cur_ptr i32) (param $proof_ptr i32)
    (param $leaf_idx i32) (param $depth i32) (param $max_depth i32) (param $root_ptr i32)
    (result i32)
    ;; Current node is LEFT child, proof[depth] is RIGHT sibling
    (call $hash_node
      (local.get $cur_ptr)
      (i32.add (local.get $proof_ptr) (i32.shl (local.get $depth) (i32.const 5)))
      (local.get $cur_ptr)
    )
    (return_call $verify_path_step
      (local.get $cur_ptr)
      (local.get $proof_ptr)
      (i32.shr_u (local.get $leaf_idx) (i32.const 1))
      (i32.add (local.get $depth) (i32.const 1))
      (local.get $max_depth)
      (local.get $root_ptr)
    )
  )

  (func $verify_as_right
    (param $cur_ptr i32) (param $proof_ptr i32)
    (param $leaf_idx i32) (param $depth i32) (param $max_depth i32) (param $root_ptr i32)
    (result i32)
    ;; proof[depth] is LEFT sibling, current node is RIGHT child
    (call $hash_node
      (i32.add (local.get $proof_ptr) (i32.shl (local.get $depth) (i32.const 5)))
      (local.get $cur_ptr)
      (local.get $cur_ptr)
    )
    (return_call $verify_path_step
      (local.get $cur_ptr)
      (local.get $proof_ptr)
      (i32.shr_u (local.get $leaf_idx) (i32.const 1))
      (i32.add (local.get $depth) (i32.const 1))
      (local.get $max_depth)
      (local.get $root_ptr)
    )
  )

  (func $verify_path_step
    (param $cur_ptr i32) (param $proof_ptr i32)
    (param $leaf_idx i32) (param $depth i32) (param $max_depth i32) (param $root_ptr i32)
    (result i32)
    ;; Base case: reached Merkle root
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $depth) (local.get $max_depth))
      (then
        (return (call $eq32 (local.get $cur_ptr) (local.get $root_ptr)))
      )
    )
    ;; Dispatch based on LSB of leaf_idx (0 = left child, 1 = right child)
    (if (i32.and (local.get $leaf_idx) (i32.const 1))
      (then
        (return_call $verify_as_right
          (local.get $cur_ptr) (local.get $proof_ptr)
          (local.get $leaf_idx) (local.get $depth) (local.get $max_depth) (local.get $root_ptr))
      )
      (else
        (return_call $verify_as_left
          (local.get $cur_ptr) (local.get $proof_ptr)
          (local.get $leaf_idx) (local.get $depth) (local.get $max_depth) (local.get $root_ptr))
      )
    )
    (unreachable)
  )

  ;; ==========================================================================
  ;; Recursive Batch Proof Verifier Driver (`return_call`)
  ;; Verifies a batch of Merkle inclusion proofs from leaf_start..leaf_end,
  ;; accumulating checksum over verified roots & tamper-rejection statuses.
  ;; ==========================================================================
  (func $verify_batch_tail
    (param $idx i32) (param $end i32) (param $step i32) (param $acc i64)
    (result i64)
    (local $ok i32)
    (local $tampered i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (local.get $end))
      (then (return (local.get $acc)))
    )

    ;; Extract depth-10 inclusion proof for leaf $idx (tree node 1024 + $idx)
    (call $extract_proof_tail
      (i32.add (i32.const 1024) (local.get $idx))
      (i32.const 0)
      (i32.const 10)
      (i32.const 1536) ;; proof_ptr = 0x0600
    )

    ;; Compute leaf hash into running buffer 0x0500 (1280)
    (call $hash_leaf
      (i32.add (i32.const 4096) (i32.shl (local.get $idx) (i32.const 5)))
      (i32.const 1280)
    )

    ;; Verify genuine inclusion proof via zero-stack return_call recursion against root at 65536 + 32
    (local.set $ok
      (call $verify_path_step
        (i32.const 1280) (i32.const 1536)
        (local.get $idx) (i32.const 0) (i32.const 10) (i32.const 65568)
      ))
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $ok) (i32.const 1))
      (then (return (i64.const 0xdeadbeef00000002)))
    )

    ;; Mix running verified root words into FNV-1a checksum
    (local.set $acc
      (i64.mul
        (i64.xor (local.get $acc)
          (i64.xor (i64.load (i32.const 1280)) (i64.extend_i32_u (local.get $idx))))
        (i64.const 1099511628211)))

    ;; Every 8th proof: flip 1 bit in sibling at level (idx & 7) and verify rejection (0)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (i32.and (local.get $idx) (i32.const 7)))
      (then
        (i32.store8
          (i32.add (i32.const 1536) (i32.shl (i32.and (local.get $idx) (i32.const 7)) (i32.const 5)))
          (i32.xor
            (i32.load8_u (i32.add (i32.const 1536) (i32.shl (i32.and (local.get $idx) (i32.const 7)) (i32.const 5))))
            (i32.const 0x80)))
        (call $hash_leaf
          (i32.add (i32.const 4096) (i32.shl (local.get $idx) (i32.const 5)))
          (i32.const 1280)
        )
        (local.set $tampered
          (call $verify_path_step
            (i32.const 1280) (i32.const 1536)
            (local.get $idx) (i32.const 0) (i32.const 10) (i32.const 65568)
          ))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $tampered) (i32.const 0))
          (then (return (i64.const 0xdeadbeef00000003)))
        )
        (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.const 0x5a)) (i64.const 1099511628211)))
      )
    )

    (return_call $verify_batch_tail
      (i32.add (local.get $idx) (local.get $step))
      (local.get $end)
      (local.get $step)
      (local.get $acc)
    )
  )

  ;; ==========================================================================
  ;; Deep Sparse Merkle Path (depth = 64) tail-call verifier stress test
  ;; Computes a 64-level authentication path root, then verifies it via
  ;; zero-stack mutual `return_call` recursion of depth 64.
  ;; ==========================================================================
  (func $build_deep_root_tail
    (param $cur_ptr i32) (param $proof_ptr i32)
    (param $path_bits i64) (param $depth i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $depth) (i32.const 64))
      (then (return))
    )
    (if (i32.wrap_i64 (i64.and (local.get $path_bits) (i64.const 1)))
      (then
        (call $hash_node
          (i32.add (local.get $proof_ptr) (i32.shl (local.get $depth) (i32.const 5)))
          (local.get $cur_ptr)
          (local.get $cur_ptr))
      )
      (else
        (call $hash_node
          (local.get $cur_ptr)
          (i32.add (local.get $proof_ptr) (i32.shl (local.get $depth) (i32.const 5)))
          (local.get $cur_ptr))
      )
    )
    (return_call $build_deep_root_tail
      (local.get $cur_ptr)
      (local.get $proof_ptr)
      (i64.shr_u (local.get $path_bits) (i64.const 1))
      (i32.add (local.get $depth) (i32.const 1))
    )
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $i i32)
    (local $j i32)
    (local $s i32)
    (local $acc i64)
    (local $ok i32)

    ;; Step 1: FIPS 180-4 self-test: SHA-256("abc") -> compare against expected at 288
    (call $sha256 (i32.const 320) (i32.const 3) (i32.const 1280))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (call $eq32 (i32.const 1280) (i32.const 288)))
      (then (return (i64.const 0xdeadbeef00000001)))
    )

    ;; Step 2: Deterministically synthesize 1024 raw 32-byte leaves at 0x1000 (4096)
    ;; and hash each leaf with 0x00 domain prefix into tree nodes[1024..2047]
    (local.set $s (i32.const 0x13579bdf))
    (local.set $i (i32.const 0))
    (loop $gen_leaves
      (local.set $j (i32.const 0))
      (loop $gen_words
        (local.set $s (i32.add (i32.mul (local.get $s) (i32.const 1664525)) (i32.const 1013904223)))
        (i32.store
          (i32.add (i32.const 4096) (i32.add (i32.shl (local.get $i) (i32.const 5)) (i32.shl (local.get $j) (i32.const 2))))
          (local.get $s))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $gen_words (i32.lt_u (local.get $j) (i32.const 8)))
      )
      (call $hash_leaf
        (i32.add (i32.const 4096) (i32.shl (local.get $i) (i32.const 5)))
        (i32.add (i32.const 65536) (i32.shl (i32.add (i32.const 1024) (local.get $i)) (i32.const 5)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $gen_leaves (i32.lt_u (local.get $i) (i32.const 1024)))
    )

    ;; Step 3: Build internal nodes 1023 down to 1 via zero-stack tail-call recursion
    (call $build_tree_tail (i32.const 1023))

    ;; Seed FNV-1a accumulator with computed Merkle root (node 1 at 65568)
    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.load (i32.const 65568))) (i64.const 1099511628211)))
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.load (i32.const 65576))) (i64.const 1099511628211)))
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.load (i32.const 65584))) (i64.const 1099511628211)))
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.load (i32.const 65592))) (i64.const 1099511628211)))

    ;; Step 4: Verify 256 inclusion proofs across the 1024-leaf tree (step = 4) via tail-call batch driver
    (local.set $acc (call $verify_batch_tail (i32.const 0) (i32.const 1024) (i32.const 4) (local.get $acc)))

    ;; Step 5: Build & verify 8 deep 64-level sparse Merkle paths (512 recursive return_call steps)
    (local.set $i (i32.const 0))
    (loop $deep_loop
      ;; Populate 64 sibling hashes at 0x0600 (1536..3583) from tree nodes
      (local.set $j (i32.const 0))
      (loop $fill_deep_sibs
        (call $copy32
          (i32.add (i32.const 1536) (i32.shl (local.get $j) (i32.const 5)))
          (i32.add (i32.const 65536) (i32.shl (i32.add (i32.const 100) (i32.add (i32.mul (local.get $i) (i32.const 64)) (local.get $j))) (i32.const 5))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $fill_deep_sibs (i32.lt_u (local.get $j) (i32.const 64)))
      )

      ;; Compute target root at 0x0520 (1312) via 64-deep tail-call path walk
      (call $hash_leaf (i32.add (i32.const 4096) (i32.shl (local.get $i) (i32.const 5))) (i32.const 1312))
      (call $build_deep_root_tail
        (i32.const 1312) (i32.const 1536)
        (i64.extend_i32_u (i32.xor (i32.mul (local.get $i) (i32.const 0x9e3779b1)) (i32.const 0x55aa55aa)))
        (i32.const 0))

      ;; Re-verify the lower 32 levels + upper 32 levels via mutual return_call verifier
      ;; (Use 32-bit leaf_idx path for $verify_path_step depth = 32, twice = 64 levels!)
      (call $hash_leaf (i32.add (i32.const 4096) (i32.shl (local.get $i) (i32.const 5))) (i32.const 1280))
      ;; Walk first 32 levels
      (drop
        (call $verify_path_step
          (i32.const 1280) (i32.const 1536)
          (i32.xor (i32.mul (local.get $i) (i32.const 0x9e3779b1)) (i32.const 0x55aa55aa))
          (i32.const 0) (i32.const 32) (i32.const 1312)))
      ;; Walk remaining 32 levels (zero upper bits of extended u32) and verify root match
      (local.set $ok
        (call $verify_path_step
          (i32.const 1280) (i32.const 2560)
          (i32.const 0)
          (i32.const 0) (i32.const 32) (i32.const 1312)))
      (@metadata.code.branch_hint "\00")
      (if (i32.ne (local.get $ok) (i32.const 1))
        (then (return (i64.const 0xdeadbeef00000004)))
      )

      (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.load (i32.const 1312))) (i64.const 1099511628211)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $deep_loop (i32.lt_u (local.get $i) (i32.const 8)))
    )

    (local.get $acc)
  )
)
