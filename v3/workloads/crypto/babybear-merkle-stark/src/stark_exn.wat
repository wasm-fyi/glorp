(module
  (import "env" "memory" (memory $mem0 1))

  ;; Wasm 3.0 Exception Tags for Merkle STARK authentication verification
  (tag $exn_merkle_mismatch (param i32 i32))  ;; (leaf_idx, depth)
  (tag $exn_ntt_domain (param i32))           ;; (bad_index)

  (global $fault_digest (mut i32) (i32.const 0x811c9dc5))

  (func (export "stark_exn_reset")
    (global.set $fault_digest (i32.const 0x811c9dc5))
  )

  ;; Compare two 8-element (32-byte) BabyBear digests in $mem0; throw on mismatch
  (func $assert_digest_eq (param $a i32) (param $b i32) (param $leaf_idx i32) (param $depth i32)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 8)))
        (if (i32.ne
              (i32.load $mem0 (i32.add (local.get $a) (i32.shl (local.get $i) (i32.const 2))))
              (i32.load $mem0 (i32.add (local.get $b) (i32.shl (local.get $i) (i32.const 2)))))
          (then
            (throw $exn_merkle_mismatch (local.get $leaf_idx) (local.get $depth))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Verify computed root vs expected root inside try_table + catch_ref + throw_ref
  ;; Returns 1 if valid, -1 if caught Merkle verification exception
  (func (export "stark_verify_root_exn") (param $computed_ptr i32) (param $expected_ptr i32) (param $leaf_idx i32) (param $depth i32) (result i32)
    (local $a0 i32)
    (local $a1 i32)
    (local $ex exnref)
    (block $on_mismatch (result i32 i32)
      (try_table (catch $exn_merkle_mismatch $on_mismatch)
        (block $rethrow (result i32 i32 exnref)
          (try_table (catch_ref $exn_merkle_mismatch $rethrow)
            (call $assert_digest_eq (local.get $computed_ptr) (local.get $expected_ptr) (local.get $leaf_idx) (local.get $depth))
            (return (i32.const 1))
          )
          (return (i32.const 1))
        )
        (local.set $ex)
        (local.set $a1)
        (local.set $a0)
        (throw_ref (local.get $ex))
      )
      (return (i32.const 1))
    )
    (local.set $a1)
    (local.set $a0)
    (global.set $fault_digest
      (i32.mul
        (i32.xor (global.get $fault_digest) (i32.xor (i32.shl (local.get $a0) (i32.const 5)) (local.get $a1)))
        (i32.const 16777619)))
    (i32.const -1)
  )

  (func (export "stark_exn_fault_digest") (result i32)
    (global.get $fault_digest)
  )
)
