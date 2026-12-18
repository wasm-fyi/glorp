// Befunge-93 80x25 toroidal 2D grid stack VM

export const GRID_W: i32 = 80;
export const GRID_H: i32 = 25;
export const GRID_SIZE: i32 = 2000;
export const STACK_CAP: i32 = 1024;
export const IO_CAP: i32 = 2048;

const GRID_PTR: usize = memory.data(GRID_SIZE);
const STACK_PTR: usize = memory.data(STACK_CAP * 4);
const IN_PTR: usize = memory.data(IO_CAP);
const OUT_PTR: usize = memory.data(IO_CAP);
const TMP_DIGITS_PTR: usize = memory.data(16);

export let sp: i32 = 0;
export let inLen: i32 = 0;
export let inPos: i32 = 0;
export let outLen: i32 = 0;

export let pcX: i32 = 0;
export let pcY: i32 = 0;
export let dx: i32 = 1;
export let dy: i32 = 0;

export let stringMode: bool = false;
export let halted: bool = false;
export let steps: u64 = 0;
export let gpOps: u32 = 0;
let rngState: u32 = 0x12345678;

@inline
export function gridGet(idx: i32): u8 {
  return load<u8>(GRID_PTR + <usize>idx);
}

@inline
function gridSet(idx: i32, val: u8): void {
  store<u8>(GRID_PTR + <usize>idx, val);
}

@inline
export function stackGet(idx: i32): i32 {
  return load<i32>(STACK_PTR + <usize>(idx << 2));
}

@inline
export function outGet(idx: i32): u8 {
  return load<u8>(OUT_PTR + <usize>idx);
}

export function resetVM(seed: u32): void {
  for (let i: i32 = 0; i < GRID_SIZE; i++) {
    gridSet(i, 32);
  }
  sp = 0;
  inLen = 0;
  inPos = 0;
  outLen = 0;
  pcX = 0;
  pcY = 0;
  dx = 1;
  dy = 0;
  stringMode = false;
  halted = false;
  steps = 0;
  gpOps = 0;
  rngState = seed == 0 ? 0x9E3779B9 : seed;
}

export function loadAt(row: i32, col: i32, line: string): void {
  if (row < 0 || row >= GRID_H || col < 0 || col >= GRID_W) return;
  const avail = GRID_W - col;
  const n = line.length < avail ? line.length : avail;
  const base = row * GRID_W + col;
  for (let c: i32 = 0; c < n; c++) {
    gridSet(base + c, u8(line.charCodeAt(c) & 0xff));
  }
}

export function loadLine(row: i32, line: string): void {
  loadAt(row, 0, line);
}

export function setInput(s: string): void {
  const n = s.length < IO_CAP ? s.length : IO_CAP;
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(IN_PTR + <usize>i, u8(s.charCodeAt(i) & 0xff));
  }
  inLen = n;
  inPos = 0;
}

export function setInputInt(val: i32): void {
  let pos: i32 = 0;
  let v = val;
  if (v < 0) {
    store<u8>(IN_PTR + <usize>pos, 45);
    pos++;
    v = -v;
  }
  if (v == 0) {
    store<u8>(IN_PTR + <usize>pos, 48);
    pos++;
  } else {
    let n: i32 = 0;
    let u = u32(v);
    while (u > 0) {
      store<u8>(TMP_DIGITS_PTR + <usize>n, u8(48 + (u % 10)));
      u /= 10;
      n++;
    }
    for (let i = n - 1; i >= 0; i--) {
      store<u8>(IN_PTR + <usize>pos, load<u8>(TMP_DIGITS_PTR + <usize>i));
      pos++;
    }
  }
  inLen = pos;
  inPos = 0;
}

@inline
function push(v: i32): void {
  if (sp < STACK_CAP) {
    store<i32>(STACK_PTR + <usize>(sp << 2), v);
    sp++;
  }
}

@inline
function pop(): i32 {
  if (sp <= 0) return 0;
  sp--;
  return load<i32>(STACK_PTR + <usize>(sp << 2));
}

@inline
function peek(): i32 {
  if (sp <= 0) return 0;
  return load<i32>(STACK_PTR + <usize>((sp - 1) << 2));
}

@inline
function advance(): void {
  let nx = pcX + dx;
  if (nx < 0) nx += GRID_W;
  else if (nx >= GRID_W) nx -= GRID_W;
  let ny = pcY + dy;
  if (ny < 0) ny += GRID_H;
  else if (ny >= GRID_H) ny -= GRID_H;
  pcX = nx;
  pcY = ny;
}

@inline
function emitByte(b: u8): void {
  if (outLen < IO_CAP) {
    store<u8>(OUT_PTR + <usize>outLen, b);
    outLen++;
  }
}

function emitInt(val: i32): void {
  let v = val;
  if (v < 0) {
    emitByte(45);
    v = -v;
  }
  if (v == 0) {
    emitByte(48);
    emitByte(32);
    return;
  }
  let n: i32 = 0;
  let u = u32(v);
  while (u > 0) {
    store<u8>(TMP_DIGITS_PTR + <usize>n, u8(48 + (u % 10)));
    u /= 10;
    n++;
  }
  for (let i = n - 1; i >= 0; i--) {
    emitByte(load<u8>(TMP_DIGITS_PTR + <usize>i));
  }
  emitByte(32);
}

function readChar(): i32 {
  if (inPos >= inLen) return -1;
  const ch = i32(load<u8>(IN_PTR + <usize>inPos));
  inPos++;
  return ch;
}

function readInt(): i32 {
  while (inPos < inLen) {
    const c = load<u8>(IN_PTR + <usize>inPos);
    if (c > 32) break;
    inPos++;
  }
  if (inPos >= inLen) return 0;
  let sign: i32 = 1;
  let c = load<u8>(IN_PTR + <usize>inPos);
  if (c == 45) {
    sign = -1;
    inPos++;
  } else if (c == 43) {
    inPos++;
  }
  let acc: i32 = 0;
  while (inPos < inLen) {
    c = load<u8>(IN_PTR + <usize>inPos);
    if (c < 48 || c > 57) break;
    acc = acc * 10 + i32(c - 48);
    inPos++;
  }
  return acc * sign;
}

@inline
function nextRandDir(): u32 {
  let s = rngState;
  s ^= s << 13;
  s ^= s >>> 17;
  s ^= s << 5;
  rngState = s;
  return s & 3;
}

export function runVM(maxSteps: u64): bool {
  while (!halted && steps < maxSteps) {
    const op = gridGet(pcY * GRID_W + pcX);
    steps++;

    if (stringMode) {
      if (op == 34) {
        stringMode = false;
      } else {
        push(i32(op));
      }
      advance();
      continue;
    }

    if (op >= 48 && op <= 57) {
      push(i32(op - 48));
    } else if (op == 32) {
      // nop
    } else if (op == 64) {
      halted = true;
      break;
    } else if (op == 62) {
      dx = 1;
      dy = 0;
    } else if (op == 60) {
      dx = -1;
      dy = 0;
    } else if (op == 94) {
      dx = 0;
      dy = -1;
    } else if (op == 118) {
      dx = 0;
      dy = 1;
    } else if (op == 63) {
      const d = nextRandDir();
      if (d == 0) {
        dx = 1;
        dy = 0;
      } else if (d == 1) {
        dx = -1;
        dy = 0;
      } else if (d == 2) {
        dx = 0;
        dy = 1;
      } else {
        dx = 0;
        dy = -1;
      }
    } else if (op == 34) {
      stringMode = true;
    } else if (op == 43) {
      const b = pop();
      const a = pop();
      push(a + b);
    } else if (op == 45) {
      const b = pop();
      const a = pop();
      push(a - b);
    } else if (op == 42) {
      const b = pop();
      const a = pop();
      push(a * b);
    } else if (op == 47) {
      const b = pop();
      const a = pop();
      push(b == 0 ? 0 : a / b);
    } else if (op == 37) {
      const b = pop();
      const a = pop();
      push(b == 0 ? 0 : a % b);
    } else if (op == 33) {
      const a = pop();
      push(a == 0 ? 1 : 0);
    } else if (op == 96) {
      const b = pop();
      const a = pop();
      push(a > b ? 1 : 0);
    } else if (op == 95) {
      const a = pop();
      dx = a == 0 ? 1 : -1;
      dy = 0;
    } else if (op == 124) {
      const a = pop();
      dx = 0;
      dy = a == 0 ? 1 : -1;
    } else if (op == 58) {
      const a = peek();
      push(a);
    } else if (op == 92) {
      const b = pop();
      const a = pop();
      push(b);
      push(a);
    } else if (op == 36) {
      pop();
    } else if (op == 46) {
      emitInt(pop());
    } else if (op == 44) {
      emitByte(u8(pop() & 0xff));
    } else if (op == 35) {
      advance();
    } else if (op == 103) {
      const gy = pop();
      const gx = pop();
      if (gx >= 0 && gx < GRID_W && gy >= 0 && gy < GRID_H) {
        push(i32(gridGet(gy * GRID_W + gx)));
      } else {
        push(0);
      }
      gpOps++;
    } else if (op == 112) {
      const py = pop();
      const px = pop();
      const pv = pop();
      if (px >= 0 && px < GRID_W && py >= 0 && py < GRID_H) {
        gridSet(py * GRID_W + px, u8(pv & 0xff));
      }
      gpOps++;
    } else if (op == 38) {
      push(readInt());
    } else if (op == 126) {
      push(readChar());
    }

    advance();
  }
  return halted;
}

export function outputEquals(expected: string): bool {
  if (outLen != expected.length) return false;
  for (let i: i32 = 0; i < outLen; i++) {
    if (outGet(i) != u8(expected.charCodeAt(i) & 0xff)) {
      return false;
    }
  }
  return true;
}
