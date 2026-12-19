// ISO 8583:1987/1993 128-field descriptor lookup table packed as u32 entries:
//   bits [31..24]: encoding kind
//   bits [23..12]: max logical length (digits for BCD, bytes for ASCII/BIN)
//   bits [11..0]:  flags (bit 0 = Luhn/PAN, bit 1 = Amount, bit 2 = EMV DE55, bit 3 = Track2)

export const FMT_NONE: u32 = 0;
export const FMT_BITMAP: u32 = 1;
export const FMT_BCD_FIXED: u32 = 2;
export const FMT_ASCII_FIXED: u32 = 3;
export const FMT_BIN_FIXED: u32 = 4;
export const FMT_LLVAR_BCD: u32 = 5;
export const FMT_LLVAR_ASCII: u32 = 6;
export const FMT_LLLVAR_ASCII: u32 = 7;
export const FMT_LLLVAR_BIN: u32 = 8;

export const FLAG_PAN: u32 = 1 << 0;
export const FLAG_AMOUNT: u32 = 1 << 1;
export const FLAG_EMV: u32 = 1 << 2;
export const FLAG_TRACK2: u32 = 1 << 3;

@inline
function desc(fmt: u32, maxLen: u32, flags: u32 = 0): u32 {
  return (fmt << 24) | ((maxLen & 0xfff) << 12) | (flags & 0xfff);
}

@inline
export function descFormat(d: u32): u32 {
  return d >>> 24;
}

@inline
export function descMaxLen(d: u32): u32 {
  return (d >>> 12) & 0xfff;
}

@inline
export function descFlags(d: u32): u32 {
  return d & 0xfff;
}

// 129 entries (DE0 unused, DE1..DE128) stored in static linear memory
const DESC_TABLE_PTR: usize = memory.data(129 * 4);
let tableInitialized: bool = false;

@inline
function setDesc(de: u32, val: u32): void {
  store<u32>(DESC_TABLE_PTR + (<usize>de << 2), val);
}

@inline
export function getFieldDesc(de: u32): u32 {
  if (de > 128) return 0;
  return load<u32>(DESC_TABLE_PTR + (<usize>de << 2));
}

export function initFieldDescriptors(): void {
  if (tableInitialized) return;
  for (let i: u32 = 0; i <= 128; i++) {
    setDesc(i, 0);
  }
  setDesc(1, desc(FMT_BITMAP, 8));
  setDesc(2, desc(FMT_LLVAR_BCD, 19, FLAG_PAN));
  setDesc(3, desc(FMT_BCD_FIXED, 6));
  setDesc(4, desc(FMT_BCD_FIXED, 12, FLAG_AMOUNT));
  setDesc(5, desc(FMT_BCD_FIXED, 12, FLAG_AMOUNT));
  setDesc(6, desc(FMT_BCD_FIXED, 12, FLAG_AMOUNT));
  setDesc(7, desc(FMT_BCD_FIXED, 10));
  setDesc(10, desc(FMT_BCD_FIXED, 8));
  setDesc(11, desc(FMT_BCD_FIXED, 6));
  setDesc(12, desc(FMT_BCD_FIXED, 6));
  setDesc(13, desc(FMT_BCD_FIXED, 4));
  setDesc(14, desc(FMT_BCD_FIXED, 4));
  setDesc(15, desc(FMT_BCD_FIXED, 4));
  setDesc(18, desc(FMT_BCD_FIXED, 4));
  setDesc(19, desc(FMT_BCD_FIXED, 3));
  setDesc(22, desc(FMT_BCD_FIXED, 3));
  setDesc(23, desc(FMT_BCD_FIXED, 3));
  setDesc(25, desc(FMT_BCD_FIXED, 2));
  setDesc(28, desc(FMT_ASCII_FIXED, 9));
  setDesc(32, desc(FMT_LLVAR_BCD, 11));
  setDesc(33, desc(FMT_LLVAR_BCD, 11));
  setDesc(35, desc(FMT_LLVAR_BCD, 37, FLAG_TRACK2));
  setDesc(37, desc(FMT_ASCII_FIXED, 12));
  setDesc(38, desc(FMT_ASCII_FIXED, 6));
  setDesc(39, desc(FMT_ASCII_FIXED, 2));
  setDesc(41, desc(FMT_ASCII_FIXED, 8));
  setDesc(42, desc(FMT_ASCII_FIXED, 15));
  setDesc(43, desc(FMT_ASCII_FIXED, 40));
  setDesc(44, desc(FMT_LLVAR_ASCII, 25));
  setDesc(48, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(49, desc(FMT_ASCII_FIXED, 3));
  setDesc(52, desc(FMT_BIN_FIXED, 8));
  setDesc(53, desc(FMT_BIN_FIXED, 8));
  setDesc(54, desc(FMT_LLLVAR_ASCII, 120));
  setDesc(55, desc(FMT_LLLVAR_BIN, 255, FLAG_EMV));
  setDesc(60, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(61, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(62, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(63, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(64, desc(FMT_BIN_FIXED, 8));
  setDesc(70, desc(FMT_BCD_FIXED, 3));
  setDesc(90, desc(FMT_ASCII_FIXED, 42));
  setDesc(95, desc(FMT_ASCII_FIXED, 42));
  setDesc(100, desc(FMT_LLVAR_BCD, 11));
  setDesc(102, desc(FMT_LLVAR_ASCII, 28));
  setDesc(103, desc(FMT_LLVAR_ASCII, 28));
  setDesc(120, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(121, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(123, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(127, desc(FMT_LLLVAR_ASCII, 999));
  setDesc(128, desc(FMT_BIN_FIXED, 8));
  tableInitialized = true;
}
