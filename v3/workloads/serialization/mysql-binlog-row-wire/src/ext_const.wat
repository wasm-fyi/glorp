(module
  ;; Extended-const MySQL binlog magic & replication header constants
  ;; Binlog file magic bytes: 0xFE 0x62 0x69 0x6E -> little-endian u32 = 0x6E6962FE
  (global $BINLOG_MAGIC_LE i32 (i32.add (i32.mul (i32.const 0x6E69) (i32.const 65536)) (i32.const 0x62FE)))
  ;; Common v4 event header length (19 bytes) + CRC32 checksum length (4 bytes) = 23 bytes overhead
  (global $EVENT_OVERHEAD_BYTES i32 (i32.add (i32.const 19) (i32.const 4)))
  ;; MySQL DATETIME2 bias = 0x8000000000ULL (1 << 39)
  (global $DATETIME2_SIGN_BIAS i64 (i64.mul (i64.const 1024) (i64.const 536870912)))

  (func (export "ext_binlog_magic_le") (result i32)
    (global.get $BINLOG_MAGIC_LE)
  )

  (func (export "ext_event_overhead") (result i32)
    (global.get $EVENT_OVERHEAD_BYTES)
  )

  (func (export "ext_datetime2_bias") (result i64)
    (global.get $DATETIME2_SIGN_BIAS)
  )
)
