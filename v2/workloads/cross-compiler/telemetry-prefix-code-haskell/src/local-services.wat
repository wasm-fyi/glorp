(module
  (import "reactor" "memory" (memory 0))
  (global $ticks (mut i64) (i64.const 0))
  (func (export "clock_time_get") (param i32 i64) (param $result i32) (result i32)
    global.get $ticks
    i64.const 1000000
    i64.add
    global.set $ticks
    local.get $result
    global.get $ticks
    i64.store
    i32.const 0)
  (func $empty (param $count i32) (param $size i32) (result i32)
    local.get $count
    i32.const 0
    i32.store
    local.get $size
    i32.const 0
    i32.store
    i32.const 0)
  (export "args_sizes_get" (func $empty))
  (export "environ_sizes_get" (func $empty))
  (func $read_empty (param i32 i32) (result i32) i32.const 0)
  (export "args_get" (func $read_empty))
  (export "environ_get" (func $read_empty))
  (func (export "random_get") (param $start i32) (param $size i32) (result i32)
    local.get $start
    i32.const 91
    local.get $size
    memory.fill
    i32.const 0)
  (func (export "sched_yield") (result i32) i32.const 0)
  (func (export "proc_exit") (param i32) unreachable)
  (func (export "poll_oneoff") (param i32 i32 i32 i32) (result i32) i32.const 52)
  (func (export "fd_close") (param i32) (result i32) i32.const 8)
  (func $no_access (param i32 i32) (result i32) i32.const 8)
  (export "fd_fdstat_get" (func $no_access))
  (export "fd_fdstat_set_flags" (func $no_access))
  (export "fd_prestat_get" (func $no_access))
  (func (export "fd_prestat_dir_name") (param i32 i32 i32) (result i32) i32.const 8)
  (func $no_io (param i32 i32 i32 i32) (result i32) i32.const 8)
  (export "fd_read" (func $no_io))
  (export "fd_write" (func $no_io))
  (func (export "fd_seek") (param i32 i64 i32 i32) (result i32) i32.const 8)
  (func $no-file (param i32 i32) (result i32) i32.const 8)
  (export "fd_filestat_get" (func $no-file))
  (func (export "path_create_directory") (param i32 i32 i32) (result i32) i32.const 8)
  (func (export "fd_filestat_set_size") (param i32 i64) (result i32) i32.const 8)
  (func (export "path_filestat_get") (param i32 i32 i32 i32 i32) (result i32) i32.const 8)
  (func (export "path_open") (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32) i32.const 8))
