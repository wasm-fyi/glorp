module addr_modes;

import cpu65816;

struct EffAddr {
    char bank;
    ushort addr;
}

fn EffAddr mk_ea(char bank, ushort addr) @inline {
    EffAddr r;
    r.bank = bank;
    r.addr = addr;
    return r;
}

fn char fetch8(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    char v = cpu65816::bus_read8(bus, cpu.pbr, cpu.pc);
    cpu.pc++;
    return v;
}

fn ushort fetch16(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    char lo = fetch8(cpu, bus);
    char hi = fetch8(cpu, bus);
    return (ushort)lo | ((ushort)hi << 8);
}

fn uint fetch24(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    uint lo = (uint)fetch8(cpu, bus);
    uint mid = (uint)fetch8(cpu, bus);
    uint hi = (uint)fetch8(cpu, bus);
    return lo | (mid << 8) | (hi << 16);
}

fn void push8(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus, char val) @inline {
    cpu65816::bus_write8(bus, 0, cpu.sp, val);
    cpu.sp--;
    if (cpu.e) cpu.sp = 0x0100 | (cpu.sp & 0x00FF);
}

fn char pop8(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    cpu.sp++;
    if (cpu.e) cpu.sp = 0x0100 | (cpu.sp & 0x00FF);
    return cpu65816::bus_read8(bus, 0, cpu.sp);
}

fn void push16(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus, ushort val) @inline {
    push8(cpu, bus, (char)((val >> 8) & 0xFF));
    push8(cpu, bus, (char)(val & 0xFF));
}

fn ushort pop16(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    char lo = pop8(cpu, bus);
    char hi = pop8(cpu, bus);
    return (ushort)lo | ((ushort)hi << 8);
}

fn ushort dp_read16(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus, ushort ea) @inline {
    char lo = cpu65816::bus_read8(bus, 0, ea);
    char hi = cpu65816::bus_read8(bus, 0, (ushort)(ea + 1));
    return (ushort)lo | ((ushort)hi << 8);
}

fn EffAddr dp_read24(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus, ushort ea) @inline {
    char lo = cpu65816::bus_read8(bus, 0, ea);
    char hi = cpu65816::bus_read8(bus, 0, (ushort)(ea + 1));
    char b  = cpu65816::bus_read8(bus, 0, (ushort)(ea + 2));
    return mk_ea(b, (ushort)lo | ((ushort)hi << 8));
}

fn EffAddr mode_dp(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort off = (ushort)fetch8(cpu, bus);
    return mk_ea(0, (ushort)(cpu.dp + off));
}

fn EffAddr mode_dp_x(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort off = (ushort)fetch8(cpu, bus);
    return mk_ea(0, (ushort)(cpu.dp + off + cpu.x));
}

fn EffAddr mode_dp_y(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort off = (ushort)fetch8(cpu, bus);
    return mk_ea(0, (ushort)(cpu.dp + off + cpu.y));
}

fn EffAddr mode_dp_ind(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort ea = (ushort)(cpu.dp + (ushort)fetch8(cpu, bus));
    return mk_ea(cpu.dbr, dp_read16(cpu, bus, ea));
}

fn EffAddr mode_dp_x_ind(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort ea = (ushort)(cpu.dp + (ushort)fetch8(cpu, bus) + cpu.x);
    return mk_ea(cpu.dbr, dp_read16(cpu, bus, ea));
}

fn EffAddr mode_dp_ind_y(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort ea = (ushort)(cpu.dp + (ushort)fetch8(cpu, bus));
    uint base = ((uint)cpu.dbr << 16) | (uint)dp_read16(cpu, bus, ea);
    uint eff = base + (uint)cpu.y;
    return mk_ea((char)((eff >> 16) & 0xFF), (ushort)(eff & 0xFFFF));
}

fn EffAddr mode_dp_ind_long(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort ea = (ushort)(cpu.dp + (ushort)fetch8(cpu, bus));
    return dp_read24(cpu, bus, ea);
}

fn EffAddr mode_dp_ind_long_y(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort ea = (ushort)(cpu.dp + (ushort)fetch8(cpu, bus));
    EffAddr base = dp_read24(cpu, bus, ea);
    uint eff = (((uint)base.bank << 16) | (uint)base.addr) + (uint)cpu.y;
    return mk_ea((char)((eff >> 16) & 0xFF), (ushort)(eff & 0xFFFF));
}

fn EffAddr mode_sr(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort off = (ushort)fetch8(cpu, bus);
    return mk_ea(0, (ushort)(cpu.sp + off));
}

fn EffAddr mode_sr_ind_y(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    ushort s_ea = (ushort)(cpu.sp + (ushort)fetch8(cpu, bus));
    uint base = ((uint)cpu.dbr << 16) | (uint)dp_read16(cpu, bus, s_ea);
    uint eff = base + (uint)cpu.y;
    return mk_ea((char)((eff >> 16) & 0xFF), (ushort)(eff & 0xFFFF));
}

fn EffAddr mode_abs(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    return mk_ea(cpu.dbr, fetch16(cpu, bus));
}

fn EffAddr mode_abs_x(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    uint base = ((uint)cpu.dbr << 16) | (uint)fetch16(cpu, bus);
    uint eff = base + (uint)cpu.x;
    return mk_ea((char)((eff >> 16) & 0xFF), (ushort)(eff & 0xFFFF));
}

fn EffAddr mode_abs_y(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    uint base = ((uint)cpu.dbr << 16) | (uint)fetch16(cpu, bus);
    uint eff = base + (uint)cpu.y;
    return mk_ea((char)((eff >> 16) & 0xFF), (ushort)(eff & 0xFFFF));
}

fn EffAddr mode_long(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    uint v = fetch24(cpu, bus);
    return mk_ea((char)((v >> 16) & 0xFF), (ushort)(v & 0xFFFF));
}

fn EffAddr mode_long_x(cpu65816::Cpu65816* cpu, cpu65816::SnesBus* bus) @inline {
    uint v = fetch24(cpu, bus) + (uint)cpu.x;
    return mk_ea((char)((v >> 16) & 0xFF), (ushort)(v & 0xFFFF));
}
