export const SCREEN_W: i32 = 256;
export const SCREEN_H: i32 = 192;
export const VRAM_SIZE: i32 = 16384;
export const CRAM_SIZE: i32 = 32;
export const FB_SIZE: i32 = SCREEN_W * SCREEN_H;

// Status bits
export const STAT_INT: u8 = 0x80;
export const STAT_OVR: u8 = 0x40;
export const STAT_COL: u8 = 0x20;

// Static memory buffers (zero-allocation, idempotent)
const vramPtr: usize = memory.data(VRAM_SIZE);
const cramPtr: usize = memory.data(CRAM_SIZE);
const regsPtr: usize = memory.data(16);
const fbPtr: usize = memory.data(FB_SIZE);
const lineBgPrioPtr: usize = memory.data(SCREEN_W);
const lineSprMaskPtr: usize = memory.data(SCREEN_W);
const lineSprIdxPtr: usize = memory.data(16);
const lineSprXPtr: usize = memory.data(32);
const lineSprRowPtr: usize = memory.data(16);

let ctrlFirstByte: u8 = 0;
let ctrlLatch: bool = false;
let vdpCode: u8 = 0;
let vdpAddr: u16 = 0;
let readBuf: u8 = 0;
let statusReg: u8 = 0;
let lineCounter: i32 = 0;
let vscrollLatch: u8 = 0;
export let frameIrqCount: u32 = 0;
export let lineIrqCount: u32 = 0;
export let collisionCount: u32 = 0;
export let overflowCount: u32 = 0;

@inline
export function readFb(idx: i32): u8 {
  return load<u8>(fbPtr + <usize>idx);
}

@inline
function readVram(addr: i32): u8 {
  return load<u8>(vramPtr + <usize>(addr & 0x3FFF));
}

@inline
function writeVram(addr: i32, val: u8): void {
  store<u8>(vramPtr + <usize>(addr & 0x3FFF), val);
}

@inline
function readCram(idx: i32): u8 {
  return load<u8>(cramPtr + <usize>(idx & 0x1F));
}

@inline
function writeCram(idx: i32, val: u8): void {
  store<u8>(cramPtr + <usize>(idx & 0x1F), val & 0x3F);
}

@inline
export function getReg(r: i32): u8 {
  return load<u8>(regsPtr + <usize>(r & 0x0F));
}

@inline
function setReg(r: i32, val: u8): void {
  store<u8>(regsPtr + <usize>(r & 0x0F), val);
}

export function resetVdp(): void {
  for (let i: i32 = 0; i < VRAM_SIZE; i++) store<u8>(vramPtr + <usize>i, 0);
  for (let i: i32 = 0; i < CRAM_SIZE; i++) store<u8>(cramPtr + <usize>i, 0);
  for (let i: i32 = 0; i < 16; i++) store<u8>(regsPtr + <usize>i, 0);
  for (let i: i32 = 0; i < FB_SIZE; i++) store<u8>(fbPtr + <usize>i, 0);

  // Sensible SMS defaults
  setReg(0, 0x04); // Mode 4
  setReg(1, 0x40); // Display enable
  setReg(2, 0xFF); // Nametable at $3800
  setReg(5, 0xFF); // SAT at $3F00
  setReg(6, 0xFF); // Sprite pattern base $2000
  setReg(10, 0xFF);

  ctrlFirstByte = 0;
  ctrlLatch = false;
  vdpCode = 0;
  vdpAddr = 0;
  readBuf = 0;
  statusReg = 0;
  lineCounter = 255;
  vscrollLatch = 0;
  frameIrqCount = 0;
  lineIrqCount = 0;
  collisionCount = 0;
  overflowCount = 0;
}

export function writeControl(val: u8): void {
  if (!ctrlLatch) {
    ctrlFirstByte = val;
    vdpAddr = (vdpAddr & 0x3F00) | <u16>val;
    ctrlLatch = true;
  } else {
    ctrlLatch = false;
    vdpCode = (val >> 6) & 0x03;
    vdpAddr = ((<u16>(val & 0x3F)) << 8) | <u16>ctrlFirstByte;
    if (vdpCode == 0) {
      readBuf = readVram(<i32>vdpAddr);
      vdpAddr = (vdpAddr + 1) & 0x3FFF;
    } else if (vdpCode == 2) {
      const regIdx = <i32>(val & 0x0F);
      setReg(regIdx, ctrlFirstByte);
    }
  }
}

export function writeData(val: u8): void {
  ctrlLatch = false;
  if (vdpCode == 3) {
    writeCram(<i32>(vdpAddr & 0x1F), val);
  } else {
    writeVram(<i32>vdpAddr, val);
  }
  readBuf = val;
  vdpAddr = (vdpAddr + 1) & 0x3FFF;
}

export function readData(): u8 {
  ctrlLatch = false;
  const ret = readBuf;
  readBuf = readVram(<i32>vdpAddr);
  vdpAddr = (vdpAddr + 1) & 0x3FFF;
  return ret;
}

export function readStatus(): u8 {
  ctrlLatch = false;
  const s = statusReg;
  statusReg = 0;
  return s;
}

export function beginFrame(): void {
  vscrollLatch = getReg(9);
  lineCounter = <i32>getReg(10);
}

export function renderScanline(y: i32): void {
  if (y < 0 || y >= SCREEN_H) return;

  // Line counter logic
  if (y == 0) {
    lineCounter = <i32>getReg(10);
  } else {
    lineCounter--;
    if (lineCounter < 0) {
      lineCounter = <i32>getReg(10);
      if ((getReg(0) & 0x10) != 0) {
        lineIrqCount++;
      }
    }
  }

  const r0 = getReg(0);
  const r1 = getReg(1);
  const r7 = getReg(7);
  const backdropColor = readCram(16 + <i32>(r7 & 0x0F));
  const rowOffset = y * SCREEN_W;

  if ((r1 & 0x40) == 0) {
    // Display blanked -> backdrop color
    for (let x: i32 = 0; x < SCREEN_W; x++) {
      store<u8>(fbPtr + <usize>(rowOffset + x), backdropColor);
    }
    return;
  }

  const nameBase: i32 = (<i32>(getReg(2) & 0x0E)) << 10; // $3800 when R2=0xFF
  const hscrollLock = (r0 & 0x40) != 0 && y < 16;
  const hscroll: i32 = hscrollLock ? 0 : <i32>getReg(8);
  const vscrollLockEn = (r0 & 0x80) != 0;
  const leftMask = (r0 & 0x20) != 0;

  // Clear per-line buffers
  for (let x: i32 = 0; x < SCREEN_W; x++) {
    store<u8>(lineBgPrioPtr + <usize>x, 0);
    store<u8>(lineSprMaskPtr + <usize>x, 0);
  }

  // Render 32 columns of background tiles
  for (let col: i32 = 0; col < 32; col++) {
    // Fine horizontal scroll shifts right by hscroll pixels
    const coarseX = (col - (hscroll >> 3)) & 31;
    const fineX = hscroll & 7;

    // Vertical scroll lock applies to rightmost 8 columns (col >= 24)
    const vs: i32 = (vscrollLockEn && col >= 24) ? 0 : <i32>vscrollLatch;
    const vy = (y + vs) % 224;
    const tileRow = vy >> 3;
    const fineY = vy & 7;

    const entryAddr = nameBase + ((tileRow * 32 + coarseX) << 1);
    const lo = <u16>readVram(entryAddr);
    const hi = <u16>readVram(entryAddr + 1);
    const entry = lo | (hi << 8);

    const tileIdx: i32 = <i32>(entry & 0x01FF);
    const hFlip = (entry & 0x0200) != 0;
    const vFlip = (entry & 0x0400) != 0;
    const palOff: i32 = (entry & 0x0800) != 0 ? 16 : 0;
    const highPrio = (entry & 0x1000) != 0;

    const py = vFlip ? (7 - fineY) : fineY;
    const patAddr = (tileIdx << 5) + (py << 2);
    const bp0 = <i32>readVram(patAddr + 0);
    const bp1 = <i32>readVram(patAddr + 1);
    const bp2 = <i32>readVram(patAddr + 2);
    const bp3 = <i32>readVram(patAddr + 3);

    for (let px: i32 = 0; px < 8; px++) {
      const bit = hFlip ? px : (7 - px);
      const cIdx =
        (((bp0 >> bit) & 1)) |
        (((bp1 >> bit) & 1) << 1) |
        (((bp2 >> bit) & 1) << 2) |
        (((bp3 >> bit) & 1) << 3);

      const sx = ((col << 3) + fineX + px) & 0xFF;
      const color = (cIdx == 0) ? backdropColor : readCram(palOff + cIdx);
      store<u8>(fbPtr + <usize>(rowOffset + sx), color);

      let prio: u8 = 0;
      if (cIdx != 0) {
        prio = highPrio ? 2 : 1;
      }
      store<u8>(lineBgPrioPtr + <usize>sx, prio);
    }
  }

  // Evaluate up to 8 sprites on scanline y from 64-entry SAT
  const satBase: i32 = (<i32>(getReg(5) & 0x7E)) << 7; // $3F00 when R5=0xFF
  const sprPatBase: i32 = ((getReg(6) & 0x04) != 0) ? 0x2000 : 0x0000;
  const tall = (r1 & 0x02) != 0;
  const zoomed = (r1 & 0x01) != 0;
  const sprH: i32 = (tall ? 16 : 8) << (zoomed ? 1 : 0);
  const sprShift: i32 = (r0 & 0x08) != 0 ? -8 : 0;

  let sprCount: i32 = 0;
  for (let i: i32 = 0; i < 64; i++) {
    const rawY = readVram(satBase + i);
    if (rawY == 0xD0) break;

    let sy: i32 = <i32>rawY + 1;
    if (sy >= 241) sy -= 256;

    const dy = y - sy;
    if (dy >= 0 && dy < sprH) {
      if (sprCount < 8) {
        const sx = <i32>readVram(satBase + 128 + (i << 1)) + sprShift;
        let tile = <i32>readVram(satBase + 128 + (i << 1) + 1);
        if (tall) tile &= ~1;
        store<u8>(lineSprIdxPtr + <usize>sprCount, <u8>tile);
        store<i32>(lineSprXPtr + (<usize>sprCount << 2), sx);
        store<u8>(lineSprRowPtr + <usize>sprCount, <u8>(zoomed ? (dy >> 1) : dy));
        sprCount++;
      } else {
        if ((statusReg & STAT_OVR) == 0) {
          overflowCount++;
        }
        statusReg |= STAT_OVR;
        break;
      }
    }
  }

  // Rasterize active sprites (priority: lowest SAT index wins)
  const sprW: i32 = zoomed ? 16 : 8;
  for (let s: i32 = 0; s < sprCount; s++) {
    const tile = <i32>load<u8>(lineSprIdxPtr + <usize>s);
    const sx0 = load<i32>(lineSprXPtr + (<usize>s << 2));
    const syRow = <i32>load<u8>(lineSprRowPtr + <usize>s);

    const patAddr = sprPatBase + (tile << 5) + (syRow << 2);
    const bp0 = <i32>readVram(patAddr + 0);
    const bp1 = <i32>readVram(patAddr + 1);
    const bp2 = <i32>readVram(patAddr + 2);
    const bp3 = <i32>readVram(patAddr + 3);

    for (let px: i32 = 0; px < sprW; px++) {
      const sx = sx0 + px;
      if (sx < 0 || sx >= SCREEN_W) continue;

      const bit = 7 - (zoomed ? (px >> 1) : px);
      const cIdx =
        (((bp0 >> bit) & 1)) |
        (((bp1 >> bit) & 1) << 1) |
        (((bp2 >> bit) & 1) << 2) |
        (((bp3 >> bit) & 1) << 3);

      if (cIdx == 0) continue;

      // Hardware sprite-sprite collision check
      if (load<u8>(lineSprMaskPtr + <usize>sx) != 0) {
        if ((statusReg & STAT_COL) == 0) {
          collisionCount++;
        }
        statusReg |= STAT_COL;
        continue; // Higher-priority earlier sprite keeps pixel
      }

      store<u8>(lineSprMaskPtr + <usize>sx, 1);

      // Only draw if BG does not have priority bit set
      if (load<u8>(lineBgPrioPtr + <usize>sx) != 2) {
        store<u8>(fbPtr + <usize>(rowOffset + sx), readCram(16 + cIdx));
      }
    }
  }

  // Left-column mask
  if (leftMask) {
    for (let x: i32 = 0; x < 8; x++) {
      store<u8>(fbPtr + <usize>(rowOffset + x), backdropColor);
    }
  }
}

export function endFrame(): void {
  statusReg |= STAT_INT;
  if ((getReg(1) & 0x20) != 0) {
    frameIrqCount++;
  }
}
