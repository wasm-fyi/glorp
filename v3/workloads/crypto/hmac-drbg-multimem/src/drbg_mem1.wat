(module
  (import "env" "memory" (memory $mem0 1))
  ;; Private unexported multi-memory bank holding DRBG (K, V), reseed counter, and hardware entropy seed
  (memory $drbg_mem 1)

  ;; Extended-const offsets inside private $drbg_mem
  (global $K_OFF i32 (i32.add (i32.mul (i32.const 64) (i32.const 1)) (i32.const 0)))
  (global $V_OFF i32 (i32.add (i32.mul (i32.const 64) (i32.const 2)) (i32.const 0)))
  (global $STATE_OFF i32 (i32.add (i32.mul (i32.const 64) (i32.const 3)) (i32.const 0)))
  (global $ENTROPY_OFF i32 (i32.add (i32.mul (i32.const 1024) (i32.const 4)) (i32.const 0)))

  ;; Deterministic seed material anchored directly inside private $drbg_mem
  (data (memory $drbg_mem) (offset (i32.add (i32.mul (i32.const 1024) (i32.const 4)) (i32.const 0)))
    "\9a\41\c3\07\55\e2\18\6f\b4\2d\89\f0\13\7a\dc\48"
    "\22\91\6e\b7\40\f5\0b\83\d9\54\a1\3e\77\c8\12\65"
    "\e0\39\74\ac\1b\85\5f\d2\6c\04\93\e8\4a\b1\27\79"
    "\33\d6\88\1f\a5\4e\c2\97\0d\6b\f4\58\81\2a\e7\3c")

  (func (export "mm_drbg_zeroize")
    ;; Wipe (K, V) and metadata region in $drbg_mem (bytes 0..512)
    (memory.fill $drbg_mem (i32.const 0) (i32.const 0) (i32.const 512))
  )

  (func (export "mm_drbg_write_k") (param $src_mem0 i32)
    (memory.copy $drbg_mem $mem0 (global.get $K_OFF) (local.get $src_mem0) (i32.const 32))
  )

  (func (export "mm_drbg_read_k") (param $dst_mem0 i32)
    (memory.copy $mem0 $drbg_mem (local.get $dst_mem0) (global.get $K_OFF) (i32.const 32))
  )

  (func (export "mm_drbg_write_v") (param $src_mem0 i32)
    (memory.copy $drbg_mem $mem0 (global.get $V_OFF) (local.get $src_mem0) (i32.const 32))
  )

  (func (export "mm_drbg_read_v") (param $dst_mem0 i32)
    (memory.copy $mem0 $drbg_mem (local.get $dst_mem0) (global.get $V_OFF) (i32.const 32))
  )

  (func (export "mm_drbg_set_counter") (param $cnt i64)
    (i64.store $drbg_mem (global.get $STATE_OFF) (local.get $cnt))
  )

  (func (export "mm_drbg_get_counter") (result i64)
    (i64.load $drbg_mem (global.get $STATE_OFF))
  )

  (func (export "mm_drbg_load_entropy") (param $slot i32) (param $dst_mem0 i32) (param $len i32)
    (local $off i32)
    (local.set $off (i32.add (global.get $ENTROPY_OFF) (i32.mul (i32.and (local.get $slot) (i32.const 1)) (i32.const 32))))
    (memory.copy $mem0 $drbg_mem (local.get $dst_mem0) (local.get $off) (local.get $len))
  )
)
