fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

pub fn benchmark() -> UInt64 {
  let sys = SmpSystem::new()
  let mut read_acc : UInt64 = 0UL

  // Phase 1: Private core-local working sets (exercises E -> M silent upgrades and L1 hits)
  for iter = 0; iter < 64; iter = iter + 1 {
    for core = 0; core < NUM_CORES; core = core + 1 {
      let base = 0x2000 + core * 0x1000
      for off = 0; off < 16; off = off + 1 {
        let addr = base + (off * 4)
        let prev = sys.read_word(core, addr)
        sys.write_word(core, addr, prev + (iter + 1).reinterpret_as_uint())
      }
    }
  }

  // Phase 2: 4-core producer-consumer ring buffer (M -> S cache-to-cache, BusUpgr, BusRdX)
  for round = 0; round < 128; round = round + 1 {
    let slot_addr = 0x6000 + ((round & 15) * 64)
    let prod = round & 3
    let cons = (round + 1) & 3
    let v = (round.reinterpret_as_uint() * 0x9E3779B1U) ^ 0x13572468U
    sys.write_word(prod, slot_addr, v)
    sys.write_word(prod, slot_addr + 4, v ^ 0xFFFFFFFFU)
    let r0 = sys.read_word(cons, slot_addr)
    let r1 = sys.read_word(cons, slot_addr + 4)
    read_acc = fnv1a_u64(read_acc, r0.to_uint64() | (r1.to_uint64() << 32))
  }

  // Phase 3: False-sharing ping-pong on adjacent 4B counters in a single 64B line
  for step = 0; step < 256; step = step + 1 {
    for core = 0; core < NUM_CORES; core = core + 1 {
      let addr = 0x1000 + core * 4
      let c = sys.read_word(core, addr)
      sys.write_word(core, addr, c + 1U)
    }
  }

  // Phase 4: Cache-line-padded counters (64B stride -> zero false sharing)
  for step = 0; step < 256; step = step + 1 {
    for core = 0; core < NUM_CORES; core = core + 1 {
      let addr = 0x1400 + core * 64
      let c = sys.read_word(core, addr)
      sys.write_word(core, addr, c + 1U)
    }
  }

  // Phase 5: 8-way conflict thrashing into set 7 (stride = 64 sets * 64B = 4096B)
  for pass = 0; pass < 32; pass = pass + 1 {
    for way_idx = 0; way_idx < 8; way_idx = way_idx + 1 {
      let core = (pass + way_idx) & 3
      let addr = (7 * 64) + way_idx * 4096 + ((pass & 3) * 4)
      let prev = sys.read_word(core, addr)
      sys.write_word(core, addr, prev ^ (pass * 17 + way_idx).reinterpret_as_uint())
    }
  }

  // Phase 6: Flush all dirty M lines to DRAM and verify bit-exact DRAM == golden
  sys.flush_all()
  if sys.stats.coherence_errors != 0UL {
    return 0xDEAD000100000000UL | sys.stats.coherence_errors
  }
  let mut h = 14695981039346656037UL
  for i = 0; i < RAM_WORDS; i = i + 1 {
    if sys.dram[i] != sys.golden[i] {
      return 0xDEAD000200000000UL | i.to_uint64()
    }
    if (i & 15) == 0 || (i >= 0x400 && i < 0x600) {
      h = fnv1a_u64(h, sys.dram[i].to_uint64())
    }
  }

  h = fnv1a_u64(h, read_acc)
  h = fnv1a_u64(h, sys.stats.hits)
  h = fnv1a_u64(h, sys.stats.misses)
  h = fnv1a_u64(h, sys.stats.bus_rd)
  h = fnv1a_u64(h, sys.stats.bus_rdx)
  h = fnv1a_u64(h, sys.stats.bus_upgr)
  h = fnv1a_u64(h, sys.stats.silent_e_to_m)
  h = fnv1a_u64(h, sys.stats.invalidations)
  h = fnv1a_u64(h, sys.stats.writebacks)
  h = fnv1a_u64(h, sys.stats.cache_to_cache)
  h = fnv1a_u64(h, sys.stats.false_sharing)
  h
}
