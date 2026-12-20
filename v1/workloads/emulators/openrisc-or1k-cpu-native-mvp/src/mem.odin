package main

RAM_SIZE :: 262144 // 256 KB big-endian memory

MemBus :: struct {
	ram: [RAM_SIZE]u8,
}

mem_reset :: proc "contextless" (m: ^MemBus) {
	for i := 0; i < RAM_SIZE; i += 1 {
		m.ram[i] = 0
	}
}

mem_r8 :: proc "contextless" (m: ^MemBus, addr: u32) -> (u8, bool) {
	if addr >= RAM_SIZE {
		return 0, false
	}
	return m.ram[addr], true
}

mem_r16 :: proc "contextless" (m: ^MemBus, addr: u32) -> (u16, bool) {
	if (addr & 1) != 0 || addr + 2 > RAM_SIZE {
		return 0, false
	}
	v := (u16(m.ram[addr]) << 8) | u16(m.ram[addr + 1])
	return v, true
}

mem_r32 :: proc "contextless" (m: ^MemBus, addr: u32) -> (u32, bool) {
	if (addr & 3) != 0 || addr + 4 > RAM_SIZE {
		return 0, false
	}
	v := (u32(m.ram[addr]) << 24) |
	     (u32(m.ram[addr + 1]) << 16) |
	     (u32(m.ram[addr + 2]) << 8) |
	     u32(m.ram[addr + 3])
	return v, true
}

mem_w8 :: proc "contextless" (m: ^MemBus, addr: u32, val: u8) -> bool {
	if addr >= RAM_SIZE {
		return false
	}
	m.ram[addr] = val
	return true
}

mem_w16 :: proc "contextless" (m: ^MemBus, addr: u32, val: u16) -> bool {
	if (addr & 1) != 0 || addr + 2 > RAM_SIZE {
		return false
	}
	m.ram[addr] = u8(val >> 8)
	m.ram[addr + 1] = u8(val & 0xFF)
	return true
}

mem_w32 :: proc "contextless" (m: ^MemBus, addr: u32, val: u32) -> bool {
	if (addr & 3) != 0 || addr + 4 > RAM_SIZE {
		return false
	}
	m.ram[addr] = u8(val >> 24)
	m.ram[addr + 1] = u8((val >> 16) & 0xFF)
	m.ram[addr + 2] = u8((val >> 8) & 0xFF)
	m.ram[addr + 3] = u8(val & 0xFF)
	return true
}
