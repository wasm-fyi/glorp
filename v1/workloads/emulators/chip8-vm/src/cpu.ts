// Complete Chip-8 Virtual Machine (4KB RAM, 16 V registers, 64x32 framebuffer,
// 16-level call stack, timers, keypad, sprite XOR blitting with VF collision).
// Uses static compile-time linear memory buffers for zero heap allocation and
// guaranteed purity across repeated benchmark() invocations.

export const RAM_SIZE: i32 = 4096;
export const FB_WIDTH: i32 = 64;
export const FB_HEIGHT: i32 = 32;
export const FB_SIZE: i32 = FB_WIDTH * FB_HEIGHT;
export const FONT_BASE: i32 = 0x050;
export const PROG_BASE: i32 = 0x200;

const RAM_PTR: usize = memory.data(4096);
const FB_PTR: usize = memory.data(2048);
const V_PTR: usize = memory.data(16);
const STACK_PTR: usize = memory.data(32); // 16 x u16
const KEYS_PTR: usize = memory.data(16);

const FONTSET: usize = memory.data<u8>([
  0xF0, 0x90, 0x90, 0x90, 0xF0, // 0
  0x20, 0x60, 0x20, 0x20, 0x70, // 1
  0xF0, 0x10, 0xF0, 0x80, 0xF0, // 2
  0xF0, 0x10, 0xF0, 0x10, 0xF0, // 3
  0x90, 0x90, 0xF0, 0x10, 0x10, // 4
  0xF0, 0x80, 0xF0, 0x10, 0xF0, // 5
  0xF0, 0x80, 0xF0, 0x90, 0xF0, // 6
  0xF0, 0x10, 0x20, 0x40, 0x40, // 7
  0xF0, 0x90, 0xF0, 0x90, 0xF0, // 8
  0xF0, 0x90, 0xF0, 0x10, 0xF0, // 9
  0xF0, 0x90, 0xF0, 0x90, 0x90, // A
  0xE0, 0x90, 0xE0, 0x90, 0xE0, // B
  0xF0, 0x80, 0x80, 0x80, 0xF0, // C
  0xE0, 0x90, 0x90, 0x90, 0xE0, // D
  0xF0, 0x80, 0xF0, 0x80, 0xF0, // E
  0xF0, 0x80, 0xF0, 0x80, 0x80  // F
]);

// Global VM register state (explicitly reset on every init())
export var pc: u16 = 0;
export var regI: u16 = 0;
export var sp: u8 = 0;
export var delayTimer: u8 = 0;
export var soundTimer: u8 = 0;
export var rngState: u32 = 0;
export var halted: bool = false;
export var totalCycles: u32 = 0;
export var totalCollisions: u32 = 0;
export var totalDraws: u32 = 0;

@inline
export function readRam(addr: i32): u8 {
  return load<u8>(RAM_PTR + <usize>(addr & 0x0FFF));
}

@inline
export function writeRam(addr: i32, val: u8): void {
  store<u8>(RAM_PTR + <usize>(addr & 0x0FFF), val);
}

@inline
export function readV(idx: i32): u8 {
  return load<u8>(V_PTR + <usize>(idx & 0x0F));
}

@inline
export function writeV(idx: i32, val: u8): void {
  store<u8>(V_PTR + <usize>(idx & 0x0F), val);
}

@inline
export function readFb(idx: i32): u8 {
  return load<u8>(FB_PTR + <usize>idx);
}

@inline
export function setKey(key: i32, pressed: u8): void {
  store<u8>(KEYS_PTR + <usize>(key & 0x0F), pressed);
}

@inline
function readKey(key: i32): u8 {
  return load<u8>(KEYS_PTR + <usize>(key & 0x0F));
}

@inline
function pushStack(val: u16): void {
  const idx = <usize>(sp & 0x0F);
  store<u16>(STACK_PTR + (idx << 1), val);
  sp = <u8>((sp + 1) & 0x0F);
}

@inline
function popStack(): u16 {
  sp = <u8>((sp - 1) & 0x0F);
  const idx = <usize>(sp & 0x0F);
  return load<u16>(STACK_PTR + (idx << 1));
}

@inline
function nextRandByte(): u8 {
  let x = rngState;
  x ^= x << 13;
  x ^= x >>> 17;
  x ^= x << 5;
  rngState = x;
  return <u8>(x & 0xFF);
}

export function clearDisplay(): void {
  for (let i: i32 = 0; i < FB_SIZE; i++) {
    store<u8>(FB_PTR + <usize>i, 0);
  }
}

export function resetCpu(seed: u32): void {
  for (let i: i32 = 0; i < RAM_SIZE; i++) {
    store<u8>(RAM_PTR + <usize>i, 0);
  }
  clearDisplay();
  for (let i: i32 = 0; i < 16; i++) {
    store<u8>(V_PTR + <usize>i, 0);
    store<u8>(KEYS_PTR + <usize>i, 0);
    store<u16>(STACK_PTR + (<usize>i << 1), 0);
  }
  // Load 80-byte hexadecimal fontset at 0x050
  for (let i: i32 = 0; i < 80; i++) {
    store<u8>(RAM_PTR + <usize>(FONT_BASE + i), load<u8>(FONTSET + <usize>i));
  }

  pc = <u16>PROG_BASE;
  regI = 0;
  sp = 0;
  delayTimer = 0;
  soundTimer = 0;
  rngState = seed != 0 ? seed : 0x9E3779B9;
  halted = false;
  totalCycles = 0;
  totalCollisions = 0;
  totalDraws = 0;
}

export function tickTimers(): void {
  if (delayTimer > 0) delayTimer -= 1;
  if (soundTimer > 0) soundTimer -= 1;
}

export function stepCpu(): void {
  if (halted) return;

  const p = <i32>pc;
  const hi = <u16>readRam(p);
  const lo = <u16>readRam(p + 1);
  const opcode: u16 = (hi << 8) | lo;
  pc = <u16>((p + 2) & 0x0FFF);
  totalCycles += 1;

  const nnn: u16 = opcode & 0x0FFF;
  const kk: u8 = <u8>(opcode & 0x00FF);
  const n: i32 = <i32>(opcode & 0x000F);
  const x: i32 = <i32>((opcode >> 8) & 0x000F);
  const y: i32 = <i32>((opcode >> 4) & 0x000F);
  const group: u16 = opcode & 0xF000;

  if (group == 0x0000) {
    if (opcode == 0x00E0) {
      // CLS
      clearDisplay();
    } else if (opcode == 0x00EE) {
      // RET
      pc = popStack();
    } else if (opcode == 0x00FD) {
      // HALT sentinel (Super-Chip exit)
      halted = true;
    }
    return;
  }

  if (group == 0x1000) {
    // 1nnn: JP addr (detect self-loop halt)
    if (nnn == <u16>p) {
      halted = true;
    } else {
      pc = nnn;
    }
    return;
  }

  if (group == 0x2000) {
    // 2nnn: CALL addr
    pushStack(pc);
    pc = nnn;
    return;
  }

  if (group == 0x3000) {
    // 3xkk: SE Vx, byte
    if (readV(x) == kk) pc = <u16>((pc + 2) & 0x0FFF);
    return;
  }

  if (group == 0x4000) {
    // 4xkk: SNE Vx, byte
    if (readV(x) != kk) pc = <u16>((pc + 2) & 0x0FFF);
    return;
  }

  if (group == 0x5000) {
    // 5xy0: SE Vx, Vy
    if (n == 0 && readV(x) == readV(y)) pc = <u16>((pc + 2) & 0x0FFF);
    return;
  }

  if (group == 0x6000) {
    // 6xkk: LD Vx, byte
    writeV(x, kk);
    return;
  }

  if (group == 0x7000) {
    // 7xkk: ADD Vx, byte
    writeV(x, <u8>((<i32>readV(x) + <i32>kk) & 0xFF));
    return;
  }

  if (group == 0x8000) {
    const vx = <i32>readV(x);
    const vy = <i32>readV(y);
    if (n == 0x0) {
      writeV(x, <u8>vy);
    } else if (n == 0x1) {
      writeV(x, <u8>(vx | vy));
    } else if (n == 0x2) {
      writeV(x, <u8>(vx & vy));
    } else if (n == 0x3) {
      writeV(x, <u8>(vx ^ vy));
    } else if (n == 0x4) {
      const sum = vx + vy;
      writeV(x, <u8>(sum & 0xFF));
      writeV(0xF, sum > 0xFF ? 1 : 0);
    } else if (n == 0x5) {
      const notBorrow: u8 = vx >= vy ? 1 : 0;
      writeV(x, <u8>((vx - vy) & 0xFF));
      writeV(0xF, notBorrow);
    } else if (n == 0x6) {
      const lsb: u8 = <u8>(vx & 1);
      writeV(x, <u8>(vx >>> 1));
      writeV(0xF, lsb);
    } else if (n == 0x7) {
      const notBorrow: u8 = vy >= vx ? 1 : 0;
      writeV(x, <u8>((vy - vx) & 0xFF));
      writeV(0xF, notBorrow);
    } else if (n == 0xE) {
      const msb: u8 = <u8>((vx >>> 7) & 1);
      writeV(x, <u8>((vx << 1) & 0xFF));
      writeV(0xF, msb);
    }
    return;
  }

  if (group == 0x9000) {
    // 9xy0: SNE Vx, Vy
    if (n == 0 && readV(x) != readV(y)) pc = <u16>((pc + 2) & 0x0FFF);
    return;
  }

  if (group == 0xA000) {
    // Annn: LD I, addr
    regI = nnn;
    return;
  }

  if (group == 0xB000) {
    // Bnnn: JP V0, addr
    pc = <u16>((<i32>nnn + <i32>readV(0)) & 0x0FFF);
    return;
  }

  if (group == 0xC000) {
    // Cxkk: RND Vx, byte
    writeV(x, nextRandByte() & kk);
    return;
  }

  if (group == 0xD000) {
    // Dxyn: DRW Vx, Vy, nibble (XOR sprite blitting with VF collision flag)
    const startX = <i32>readV(x) & 63;
    const startY = <i32>readV(y) & 31;
    let collided: u8 = 0;

    for (let row: i32 = 0; row < n; row++) {
      const spriteByte = readRam(<i32>regI + row);
      const py = (startY + row) & 31;
      const rowOffset = py * FB_WIDTH;
      for (let col: i32 = 0; col < 8; col++) {
        if (((<i32>spriteByte) & (0x80 >>> col)) != 0) {
          const px = (startX + col) & 63;
          const idx = rowOffset + px;
          const prev = readFb(idx);
          if (prev != 0) {
            collided = 1;
          }
          store<u8>(FB_PTR + <usize>idx, prev ^ 1);
        }
      }
    }

    writeV(0xF, collided);
    totalDraws += 1;
    if (collided != 0) {
      totalCollisions += 1;
    }
    return;
  }

  if (group == 0xE000) {
    const keyIdx = <i32>(readV(x) & 0x0F);
    if (kk == 0x9E) {
      if (readKey(keyIdx) != 0) pc = <u16>((pc + 2) & 0x0FFF);
    } else if (kk == 0xA1) {
      if (readKey(keyIdx) == 0) pc = <u16>((pc + 2) & 0x0FFF);
    }
    return;
  }

  if (group == 0xF000) {
    if (kk == 0x07) {
      writeV(x, delayTimer);
    } else if (kk == 0x0A) {
      // Wait for key press; scan 0..15 deterministically
      let found: i32 = -1;
      for (let k: i32 = 0; k < 16; k++) {
        if (readKey(k) != 0) {
          found = k;
          break;
        }
      }
      if (found >= 0) {
        writeV(x, <u8>found);
      } else {
        pc = <u16>((pc - 2) & 0x0FFF);
      }
    } else if (kk == 0x15) {
      delayTimer = readV(x);
    } else if (kk == 0x18) {
      soundTimer = readV(x);
    } else if (kk == 0x1E) {
      const sum = <i32>regI + <i32>readV(x);
      writeV(0xF, sum > 0x0FFF ? 1 : 0);
      regI = <u16>(sum & 0x0FFF);
    } else if (kk == 0x29) {
      const digit = <i32>(readV(x) & 0x0F);
      regI = <u16>(FONT_BASE + digit * 5);
    } else if (kk == 0x33) {
      // BCD representation of Vx at I, I+1, I+2
      const val = <i32>readV(x);
      const base = <i32>regI;
      writeRam(base, <u8>(val / 100));
      writeRam(base + 1, <u8>((val / 10) % 10));
      writeRam(base + 2, <u8>(val % 10));
    } else if (kk == 0x55) {
      const base = <i32>regI;
      for (let r: i32 = 0; r <= x; r++) {
        writeRam(base + r, readV(r));
      }
    } else if (kk == 0x65) {
      const base = <i32>regI;
      for (let r: i32 = 0; r <= x; r++) {
        writeV(r, readRam(base + r));
      }
    }
  }
}
