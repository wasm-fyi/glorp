(module
  (import "env" "memory" (memory $mem0 1))
  ;; Isolated secondary memory for extracted initramfs VFS inode table and payload slab
  ;; 0x00000..0x03FFF: inode table (64 entries x 64 bytes)
  ;; 0x04000..0x07FFF: path name pool
  ;; 0x08000..0x3FFFF: extracted file payload slab
  (memory $vfs_mem 4)

  (global $inode_count (mut i32) (i32.const 0))
  (global $name_cursor (mut i32) (i32.const 0x4000))
  (global $data_cursor (mut i32) (i32.const 0x8000))

  (func (export "cpio_mm_reset")
    (global.set $inode_count (i32.const 0))
    (global.set $name_cursor (i32.const 0x4000))
    (global.set $data_cursor (i32.const 0x8000))
    (memory.fill $vfs_mem (i32.const 0) (i32.const 0) (i32.const 0x4000))
  )

  (func (export "cpio_mm_inode_count") (result i32)
    (global.get $inode_count)
  )

  ;; Stores one extracted VFS entry into $vfs_mem and copies name+payload from $mem0
  ;; Returns slot index or -1 on overflow
  (func (export "cpio_mm_push_entry")
    (param $ino i32) (param $mode i32) (param $nlink i32) (param $mtime i32)
    (param $filesize i32) (param $devmaj i32) (param $devmin i32)
    (param $rdevmaj i32) (param $rdevmin i32) (param $check i32)
    (param $name_ptr i32) (param $name_len i32)
    (param $data_ptr i32)
    (result i32)
    (local $idx i32)
    (local $slot i32)
    (local $n_off i32)
    (local $d_off i32)

    (local.set $idx (global.get $inode_count))
    (if (i32.ge_u (local.get $idx) (i32.const 256))
      (then (return (i32.const -1)))
    )
    (local.set $n_off (global.get $name_cursor))
    (local.set $d_off (global.get $data_cursor))
    (if (i32.gt_u (i32.add (local.get $n_off) (local.get $name_len)) (i32.const 0x8000))
      (then (return (i32.const -1)))
    )
    (if (i32.gt_u (i32.add (local.get $d_off) (local.get $filesize)) (i32.const 0x40000))
      (then (return (i32.const -1)))
    )

    ;; Cross-memory copy from linear memory 0 ($mem0) -> isolated $vfs_mem
    (memory.copy $vfs_mem $mem0 (local.get $n_off) (local.get $name_ptr) (local.get $name_len))
    (if (i32.gt_u (local.get $filesize) (i32.const 0))
      (then
        (memory.copy $vfs_mem $mem0 (local.get $d_off) (local.get $data_ptr) (local.get $filesize))
      )
    )

    (local.set $slot (i32.shl (local.get $idx) (i32.const 6)))
    (i32.store $vfs_mem (local.get $slot) (local.get $ino))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 4)) (local.get $mode))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 8)) (local.get $nlink))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 12)) (local.get $mtime))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 16)) (local.get $filesize))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 20)) (local.get $devmaj))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 24)) (local.get $devmin))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 28)) (local.get $rdevmaj))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 32)) (local.get $rdevmin))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 36)) (local.get $check))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 40)) (local.get $n_off))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 44)) (local.get $name_len))
    (i32.store $vfs_mem (i32.add (local.get $slot) (i32.const 48)) (local.get $d_off))

    (global.set $inode_count (i32.add (local.get $idx) (i32.const 1)))
    (global.set $name_cursor (i32.add (local.get $n_off) (local.get $name_len)))
    (global.set $data_cursor (i32.add (local.get $d_off) (local.get $filesize)))
    (local.get $idx)
  )

  ;; Reads metadata field from inode slot (field offset in bytes: 0,4,8,...,48)
  (func (export "cpio_mm_get_field") (param $idx i32) (param $foff i32) (result i32)
    (i32.load $vfs_mem (i32.add (i32.shl (local.get $idx) (i32.const 6)) (local.get $foff)))
  )

  (func $digest_bytes_step (param $h i64) (param $ptr i32) (param $rem i32) (result i64)
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then (return (local.get $h)))
    )
    (return_call $digest_bytes_step
      (i64.mul
        (i64.xor (local.get $h) (i64.load8_u $vfs_mem (local.get $ptr)))
        (i64.const 1099511628211))
      (i32.add (local.get $ptr) (i32.const 1))
      (i32.sub (local.get $rem) (i32.const 1))
    )
  )

  ;; FNV-1a 64-bit hash over all extracted VFS inodes, names, and payloads in $vfs_mem
  (func (export "cpio_mm_digest_vfs") (result i64)
    (local $h i64)
    (local $i i32)
    (local $n i32)
    (local $slot i32)
    (local $k i32)
    (local $n_off i32)
    (local $n_len i32)
    (local $d_off i32)
    (local $d_len i32)

    (local.set $h (i64.const -3750763034362895579)) ;; 14695981039346656037
    (local.set $n (global.get $inode_count))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $slot (i32.shl (local.get $i) (i32.const 6)))
        ;; hash first 40 bytes of metadata
        (local.set $k (i32.const 0))
        (block $md_done
          (loop $md_lp
            (br_if $md_done (i32.ge_u (local.get $k) (i32.const 40)))
            (local.set $h
              (i64.mul
                (i64.xor (local.get $h) (i64.extend_i32_u (i32.load $vfs_mem (i32.add (local.get $slot) (local.get $k)))))
                (i64.const 1099511628211)))
            (local.set $k (i32.add (local.get $k) (i32.const 4)))
            (br $md_lp)
          )
        )
        (local.set $n_off (i32.load $vfs_mem (i32.add (local.get $slot) (i32.const 40))))
        (local.set $n_len (i32.load $vfs_mem (i32.add (local.get $slot) (i32.const 44))))
        (local.set $h (call $digest_bytes_step (local.get $h) (local.get $n_off) (local.get $n_len)))
        (local.set $d_off (i32.load $vfs_mem (i32.add (local.get $slot) (i32.const 48))))
        (local.set $d_len (i32.load $vfs_mem (i32.add (local.get $slot) (i32.const 16))))
        (local.set $h (call $digest_bytes_step (local.get $h) (local.get $d_off) (local.get $d_len)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
