fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h ^ v
  x = x * 0x100000001b3UL
  x = x ^ (x >> 33)
  x = x * 0xff51afd7ed558ccdUL
  x = x ^ (x >> 33)
  x
}

fn hash_cpu(cpu : Sh2Cpu, h0 : UInt64) -> UInt64 {
  let mut h = h0
  for i = 0; i < 16; i = i + 1 {
    h = mix64(h, cpu.r[i].to_uint64())
  }
  h = mix64(h, cpu.sr.to_uint64())
  h = mix64(h, cpu.gbr.to_uint64())
  h = mix64(h, cpu.vbr.to_uint64())
  h = mix64(h, cpu.pr.to_uint64())
  h = mix64(h, (cpu.mach.to_uint64() << 32) | cpu.macl.to_uint64())
  h = mix64(h, cpu.cycles)
  h = mix64(h, (cpu.delay_slots.to_uint64() << 32) | cpu.mac_ops.to_uint64())
  h = mix64(h, cpu.div_steps.to_uint64())
  for addr = 0; addr < RAM_SIZE; addr = addr + 4 {
    let w = cpu.bus.read32(addr.reinterpret_as_uint())
    if w != 0U {
      h = mix64(h, (addr.to_uint64() << 32) | w.to_uint64())
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let cpu = Sh2Cpu::new()
  let mut h = 0xcbf29ce484222325UL

  // Workload 1: 64-tap 32x32->64 MAC.L loop + PC-relative literal pool + DT/BF/S delayed branch
  load_mac_dsp_program(cpu)
  cpu.run(5000U)
  if !cpu.halted || cpu.mac_ops != 64U {
    return 0xDEAD0001UL
  }
  h = hash_cpu(cpu, h)

  // Workload 2: SH-2 hardware division unit (100000 / 37 == 2702) + BSR/RTS + TRAPA/RTE + GBR
  load_div_and_trap_program(cpu)
  cpu.run(5000U)
  if !cpu.halted || cpu.r[6] != 2702U || cpu.r[7] != 1U || cpu.div_steps != 32U {
    return 0xDEAD0002UL
  }
  h = hash_cpu(cpu, h)

  h
}
