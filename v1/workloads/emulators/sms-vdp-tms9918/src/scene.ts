import { writeControl, writeData } from "./vdp";

function setVdpReg(reg: u8, val: u8): void {
  writeControl(val);
  writeControl(0x80 | (reg & 0x0F));
}

function setVramWrite(addr: u16): void {
  writeControl(<u8>(addr & 0xFF));
  writeControl(0x40 | <u8>((addr >> 8) & 0x3F));
}

function setCramWrite(idx: u8): void {
  writeControl(idx & 0x1F);
  writeControl(0xC0);
}

// Write a 4bpp planar 8x8 tile at pattern index `tileIdx`
function writePlanarTile(tileIdx: i32, kind: i32): void {
  setVramWrite(<u16>(tileIdx << 5));
  for (let row: i32 = 0; row < 8; row++) {
    let p0: u8 = 0;
    let p1: u8 = 0;
    let p2: u8 = 0;
    let p3: u8 = 0;

    for (let col: i32 = 0; col < 8; col++) {
      let c: i32 = 0;
      if (kind == 1) {
        // Brick pattern
        const mortar = (row == 0 || row == 4) || ((row < 4 && col == 0) || (row >= 4 && col == 4));
        c = mortar ? 1 : (2 + ((row + col) & 3));
      } else if (kind == 2) {
        // High-priority HUD bar frame
        c = (row == 0 || row == 7 || col == 0 || col == 7) ? 7 : 12;
      } else if (kind == 3) {
        // Checker / starfield
        c = ((row ^ col) == 3) ? 14 : (((row * 5 + col * 3) & 7) == 0 ? 5 : 0);
      } else if (kind == 4) {
        // Circular / diamond sprite
        const dx = col * 2 - 7;
        const dy = row * 2 - 7;
        const d2 = dx * dx + dy * dy;
        c = (d2 <= 18) ? 15 : ((d2 <= 42) ? 9 : 0);
      } else if (kind == 5) {
        // 8x16 lower sprite thruster/wing
        c = (col >= 2 && col <= 5 && row < 6) ? (4 + (row & 3)) : 0;
      } else {
        // Diagonal tech tile
        c = (((row + col + kind) & 3) == 0) ? (3 + (kind & 7)) : 1;
      }

      const bit = <u8>(7 - col);
      if ((c & 1) != 0) p0 |= <u8>(1 << bit);
      if ((c & 2) != 0) p1 |= <u8>(1 << bit);
      if ((c & 4) != 0) p2 |= <u8>(1 << bit);
      if ((c & 8) != 0) p3 |= <u8>(1 << bit);
    }

    writeData(p0);
    writeData(p1);
    writeData(p2);
    writeData(p3);
  }
}

export function loadSmsScene(): void {
  // Enable Mode 4, H-scroll lock (bit 6), V-scroll lock (bit 7), left mask (bit 5), line IRQ (bit 4)
  setVdpReg(0, 0xF4);
  // Display enable (bit 6), frame IRQ enable (bit 5), 8x16 sprites (bit 1)
  setVdpReg(1, 0x62);
  setVdpReg(2, 0xFF); // Nametable $3800
  setVdpReg(5, 0xFF); // SAT $3F00
  setVdpReg(6, 0xFF); // Sprite patterns $2000
  setVdpReg(7, 0x01); // Backdrop color 1
  setVdpReg(10, 47);  // Line IRQ every 48 scanlines

  // Upload 32 CRAM colors (00BBGGRR)
  setCramWrite(0);
  for (let i: i32 = 0; i < 32; i++) {
    const c: u8 = <u8>(((i * 11 + 5) ^ (i >> 1)) & 0x3F);
    writeData(c);
  }

  // Upload BG tiles (0..15) and Sprite tiles (256..271 at $2000)
  for (let t: i32 = 0; t < 16; t++) {
    writePlanarTile(t, t % 6);
  }
  for (let t: i32 = 0; t < 16; t++) {
    writePlanarTile(256 + t, (t & 1) == 0 ? 4 : 5);
  }

  // Populate 32x28 nametable at $3800
  setVramWrite(0x3800);
  for (let row: i32 = 0; row < 28; row++) {
    for (let col: i32 = 0; col < 32; col++) {
      let tile: u16 = 0;
      let flags: u16 = 0;
      if (row < 2) {
        // Top HUD locked against horizontal scroll
        tile = 2;
        flags = 0x1000; // High priority over sprites
      } else if (col >= 24) {
        // Right sidebar locked against vertical scroll
        tile = <u16>(1 + ((row + col) & 3));
        flags = 0x0800; // Alt palette
      } else {
        tile = <u16>(((row * 3 + col) % 12) + 1);
        if ((row & 1) != 0) flags |= 0x0200; // H-flip
        if ((col & 1) != 0) flags |= 0x0400; // V-flip
        if (((row + col) & 7) == 0) flags |= 0x1000; // Foreground high-prio pillars
      }
      const entry = tile | flags;
      writeData(<u8>(entry & 0xFF));
      writeData(<u8>((entry >> 8) & 0xFF));
    }
  }
}

export function updateSceneFrame(frame: i32): void {
  // Update scroll registers R8/R9
  setVdpReg(8, <u8>((frame * 7) & 0xFF));
  setVdpReg(9, <u8>((frame * 5) % 224));

  // Toggle 8x16 vs 8x8 + zoom on alternating frames
  const r1: u8 = (frame & 1) == 0 ? 0x62 : 0x61;
  setVdpReg(1, r1);

  // Populate SAT at $3F00: 14 sprites, including 10 on scanline y=80 on frame 2 to trigger OVR,
  // and overlapping sprites to trigger COL!
  const count: i32 = 14;
  setVramWrite(0x3F00);
  for (let i: i32 = 0; i < count; i++) {
    let sy: i32 = (frame == 2 && i < 10) ? 76 : (12 + ((i * 19 + frame * 11) % 160));
    writeData(<u8>sy);
  }
  writeData(0xD0); // SAT terminator

  setVramWrite(0x3F80);
  for (let i: i32 = 0; i < count; i++) {
    // Make sprite 0 and sprite 1 overlap on frame >= 1 to force hardware COL
    const sx: i32 = (i <= 1 && frame >= 1) ? (96 + i * 2) : ((16 + i * 21 + frame * 9) & 0xFF);
    const tile: i32 = (i & 3) * 2;
    writeData(<u8>sx);
    writeData(<u8>tile);
  }
}
