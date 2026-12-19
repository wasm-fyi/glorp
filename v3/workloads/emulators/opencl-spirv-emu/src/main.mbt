fn mix64(h : Int64, v : Int64) -> Int64 {
  let x = (h ^ v) * 0x100000001B3L
  x ^ ((x.reinterpret_as_uint64() >> 29).reinterpret_as_int64())
}

fn run_blelloch_kernel(stats : ExecStats, h_in : Int64) -> Int64 raise SpirvTrap {
  let spirv_words = build_blelloch_scan_spirv()
  let mod = decode_spirv_module(spirv_words)

  let num_wgs = 4
  let per_wg = 128
  let total = num_wgs * per_wg

  let in_words : Array[Int] = []
  for i = 0; i < total; i = i + 1 {
    in_words.push(((i * 17 + 5) % 97) + 1)
  }
  let out_words = Array::make(total, 0)
  let block_sums = Array::make(num_wgs, 0)

  let mem = MemoryContext::new()
  mem.bind_global(0, MemorySlab::from_words(in_words, true, "scan_in"))
  mem.bind_global(1, MemorySlab::from_words(out_words, false, "scan_out"))
  mem.bind_global(2, MemorySlab::from_words(block_sums, false, "scan_block_sums"))

  dispatch_kernel(mod, mem, (num_wgs, 1, 1), stats)

  // Verify exclusive prefix scan per workgroup against CPU reference
  let mut h = h_in
  for wg = 0; wg < num_wgs; wg = wg + 1 {
    let base = wg * per_wg
    let mut acc = 0
    for j = 0; j < per_wg; j = j + 1 {
      if out_words[base + j] != acc {
        abort("blelloch_scan mismatch at wg=" + wg.to_string() + " j=" + j.to_string())
      }
      acc = acc + in_words[base + j]
      h = mix64(h, out_words[base + j].to_int64())
    }
    if block_sums[wg] != acc {
      abort("blelloch_scan block_sum mismatch at wg=" + wg.to_string())
    }
    h = mix64(h, block_sums[wg].to_int64())
  }
  h
}

fn run_matmul_kernel(stats : ExecStats, h_in : Int64) -> Int64 raise SpirvTrap {
  let spirv_words = build_tiled_matmul_spirv()
  let mod = decode_spirv_module(spirv_words)

  let m = 16
  let n = 16
  let k_dim = 16
  let num_tiles = 2

  let a_words : Array[Int] = []
  let b_words : Array[Int] = []
  let quarter : Float = Float::from_int(1) / Float::from_int(4)
  for i = 0; i < m * k_dim; i = i + 1 {
    let va = Float::from_int(((i * 7 + 3) % 13) - 6) * quarter
    a_words.push(va.reinterpret_as_int())
  }
  for i = 0; i < k_dim * n; i = i + 1 {
    let vb = Float::from_int(((i * 11 + 1) % 11) - 5) * quarter
    b_words.push(vb.reinterpret_as_int())
  }
  let c_words = Array::make(m * n, 0)

  let mem = MemoryContext::new()
  mem.bind_uniform(0, MemorySlab::from_words([m, n, k_dim, num_tiles], true, "dims"))
  mem.bind_global(1, MemorySlab::from_words(a_words, true, "mat_a"))
  mem.bind_global(2, MemorySlab::from_words(b_words, true, "mat_b"))
  mem.bind_global(3, MemorySlab::from_words(c_words, false, "mat_c"))

  dispatch_kernel(mod, mem, (2, 2, 1), stats)

  // Verify C = A * B against CPU Float32 reference
  let mut h = h_in
  for r = 0; r < m; r = r + 1 {
    for c = 0; c < n; c = c + 1 {
      let mut ref_acc : Float = Float::from_int(0)
      for k = 0; k < k_dim; k = k + 1 {
        let va = Float::reinterpret_from_int(a_words[r * k_dim + k])
        let vb = Float::reinterpret_from_int(b_words[k * n + c])
        ref_acc = ref_acc + va * vb
      }
      let got_bits = c_words[r * n + c]
      let ref_bits = ref_acc.reinterpret_as_int()
      if got_bits != ref_bits {
        abort("tiled_matmul_f32 mismatch at (" + r.to_string() + "," + c.to_string() + ")")
      }
      h = mix64(h, got_bits.to_int64())
    }
  }
  h
}

fn run_histogram_kernel(stats : ExecStats, h_in : Int64) -> Int64 raise SpirvTrap {
  let spirv_words = build_histogram_reduce_spirv()
  let mod = decode_spirv_module(spirv_words)

  let num_wgs = 4
  let total_elems = num_wgs * 64 * 4 // 1024 elements

  let data_words : Array[Int] = []
  let ref_hist = Array::make(16, 0)
  let mut seed = 0x12345678
  for i = 0; i < total_elems; i = i + 1 {
    seed = seed * 1664525 + 1013904223
    let v = (seed.reinterpret_as_uint() >> 16).reinterpret_as_int()
    data_words.push(v)
    let bin = v & 15
    ref_hist[bin] = ref_hist[bin] + 1
  }

  let global_hist = Array::make(16, 0)
  let wg_totals = Array::make(num_wgs, 0)

  let mem = MemoryContext::new()
  mem.bind_global(0, MemorySlab::from_words(data_words, true, "hist_data"))
  mem.bind_global(1, MemorySlab::from_words(global_hist, false, "global_hist"))
  mem.bind_global(2, MemorySlab::from_words(wg_totals, false, "wg_totals"))

  dispatch_kernel(mod, mem, (num_wgs, 1, 1), stats)

  let mut h = h_in
  for b = 0; b < 16; b = b + 1 {
    if global_hist[b] != ref_hist[b] {
      abort("histogram_reduce bin mismatch at bin=" + b.to_string())
    }
    h = mix64(h, global_hist[b].to_int64())
  }
  for wg = 0; wg < num_wgs; wg = wg + 1 {
    if wg_totals[wg] != 256 {
      abort("histogram_reduce wg_total mismatch at wg=" + wg.to_string())
    }
    h = mix64(h, wg_totals[wg].to_int64())
  }
  h
}

fn verify_memory_traps(h_in : Int64) -> Int64 {
  let mem = MemoryContext::new()
  mem.bind_uniform(0, MemorySlab::from_words([42], true, "trap_uniform"))
  let empty_map : Map[Int, MemorySlab] = Map([])
  let mut traps_caught = 0

  try {
    let _ = mem.load_word(SpirvPtr::new(SC_UNIFORM, 0, 5, 0), empty_map, empty_map)
  } catch {
    OutOfBounds(_) => traps_caught = traps_caught + 1
    _ => abort("expected OutOfBounds trap")
  }

  try {
    mem.store_word(SpirvPtr::new(SC_UNIFORM, 0, 0, 0), 99, empty_map, empty_map)
  } catch {
    ReadOnlyMemory(_) => traps_caught = traps_caught + 1
    _ => abort("expected ReadOnlyMemory trap")
  }

  if traps_caught != 2 {
    abort("memory trap verification failed")
  }
  mix64(h_in, traps_caught.to_int64())
}

pub fn benchmark() -> Int64 {
  let stats = ExecStats::new()
  let mut h = 0xCBF29CE484222325L

  try {
    h = run_blelloch_kernel(stats, h)
    h = run_matmul_kernel(stats, h)
    h = run_histogram_kernel(stats, h)
  } catch {
    _ => abort("unexpected SpirvTrap during benchmark execution")
  }
  h = verify_memory_traps(h)

  if stats.barriers_synced == 0 ||
    stats.mem_barriers == 0 ||
    stats.atomics_executed == 0 ||
    stats.phi_resolutions == 0 ||
    stats.branches_taken == 0 ||
    stats.mem_loads == 0 ||
    stats.mem_stores == 0 ||
    stats.workgroups_dispatched != 12 {
    abort("SPIR-V emulator invariant violated")
  }

  h = mix64(h, stats.ssa_instrs)
  h = mix64(h, stats.barriers_synced.to_int64())
  h = mix64(h, stats.mem_barriers.to_int64())
  h = mix64(h, stats.atomics_executed.to_int64())
  h = mix64(h, stats.phi_resolutions.to_int64())
  h = mix64(h, stats.branches_taken.to_int64())
  h = mix64(h, stats.mem_loads.to_int64())
  h = mix64(h, stats.mem_stores.to_int64())
  h = mix64(h, stats.workgroups_dispatched.to_int64())
  h
}
