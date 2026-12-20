/// 64KB big-endian memory bus for Hitachi SH-2 CPU.

pub const RAM_SIZE : Int = 65536
pub const RAM_MASK : Int = 65535

pub struct Sh2Bus {
  ram : FixedArray[Byte]
  mut reads : UInt
  mut writes : UInt
}

pub fn Sh2Bus::new() -> Sh2Bus {
  { ram: FixedArray::make(RAM_SIZE, b'\x00'), reads: 0U, writes: 0U }
}

pub fn Sh2Bus::reset(self : Sh2Bus) -> Unit {
  for i = 0; i < RAM_SIZE; i = i + 1 {
    self.ram[i] = b'\x00'
  }
  self.reads = 0U
  self.writes = 0U
}

pub fn Sh2Bus::read8(self : Sh2Bus, addr : UInt) -> UInt {
  self.reads = self.reads + 1U
  self.ram[(addr & RAM_MASK.reinterpret_as_uint()).reinterpret_as_int()].to_int().reinterpret_as_uint() & 0xFFU
}

pub fn Sh2Bus::read8_sext(self : Sh2Bus, addr : UInt) -> UInt {
  let b = self.read8(addr)
  if (b & 0x80U) != 0U {
    b | 0xFFFFFF00U
  } else {
    b
  }
}

pub fn Sh2Bus::read16(self : Sh2Bus, addr : UInt) -> UInt {
  self.reads = self.reads + 1U
  let a = (addr & RAM_MASK.reinterpret_as_uint()).reinterpret_as_int()
  let b0 = self.ram[a].to_int().reinterpret_as_uint() & 0xFFU
  let b1 = self.ram[(a + 1) & RAM_MASK].to_int().reinterpret_as_uint() & 0xFFU
  (b0 << 8) | b1
}

pub fn Sh2Bus::read16_sext(self : Sh2Bus, addr : UInt) -> UInt {
  let w = self.read16(addr)
  if (w & 0x8000U) != 0U {
    w | 0xFFFF0000U
  } else {
    w
  }
}

pub fn Sh2Bus::read32(self : Sh2Bus, addr : UInt) -> UInt {
  self.reads = self.reads + 1U
  let a = (addr & RAM_MASK.reinterpret_as_uint()).reinterpret_as_int()
  let b0 = self.ram[a].to_int().reinterpret_as_uint() & 0xFFU
  let b1 = self.ram[(a + 1) & RAM_MASK].to_int().reinterpret_as_uint() & 0xFFU
  let b2 = self.ram[(a + 2) & RAM_MASK].to_int().reinterpret_as_uint() & 0xFFU
  let b3 = self.ram[(a + 3) & RAM_MASK].to_int().reinterpret_as_uint() & 0xFFU
  (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
}

pub fn Sh2Bus::write8(self : Sh2Bus, addr : UInt, val : UInt) -> Unit {
  self.writes = self.writes + 1U
  self.ram[(addr & RAM_MASK.reinterpret_as_uint()).reinterpret_as_int()] = (val & 0xFFU).reinterpret_as_int().to_byte()
}

pub fn Sh2Bus::write16(self : Sh2Bus, addr : UInt, val : UInt) -> Unit {
  self.writes = self.writes + 1U
  let a = (addr & RAM_MASK.reinterpret_as_uint()).reinterpret_as_int()
  self.ram[a] = ((val >> 8) & 0xFFU).reinterpret_as_int().to_byte()
  self.ram[(a + 1) & RAM_MASK] = (val & 0xFFU).reinterpret_as_int().to_byte()
}

pub fn Sh2Bus::write32(self : Sh2Bus, addr : UInt, val : UInt) -> Unit {
  self.writes = self.writes + 1U
  let a = (addr & RAM_MASK.reinterpret_as_uint()).reinterpret_as_int()
  self.ram[a] = ((val >> 24) & 0xFFU).reinterpret_as_int().to_byte()
  self.ram[(a + 1) & RAM_MASK] = ((val >> 16) & 0xFFU).reinterpret_as_int().to_byte()
  self.ram[(a + 2) & RAM_MASK] = ((val >> 8) & 0xFFU).reinterpret_as_int().to_byte()
  self.ram[(a + 3) & RAM_MASK] = (val & 0xFFU).reinterpret_as_int().to_byte()
}
