// SNES SPC700 + S-DSP program & BRR sample suite builder.

import { Spc700 } from "./spc700";

function writeBrrBlock(
  aram: StaticArray<u8>,
  addr: u16,
  shift: u8,
  filter: u8,
  isLoop: bool,
  isEnd: bool,
  seed: u32
): u32 {
  const hdr: u8 = ((shift & 0xF) << 4) | ((filter & 3) << 2) | (isLoop ? 2 : 0) | (isEnd ? 1 : 0);
  unchecked(aram[addr] = hdr);
  let s = seed;
  for (let i: u16 = 1; i <= 8; i++) {
    s = s * 1664525 + 1013904223;
    unchecked(aram[(addr + i) & 0xFFFF] = <u8>((s >>> 20) & 0xFF));
  }
  return s;
}

class AsmCursor {
  spc: Spc700;
  p: u16;
  constructor(spc: Spc700, p: u16) {
    this.spc = spc;
    this.p = p;
  }
  emit(b: u8): void {
    unchecked(this.spc.aram[this.p] = b);
    this.p = (this.p + 1) & 0xFFFF;
  }
  emit16(w: u16): void {
    this.emit(<u8>(w & 0xFF));
    this.emit(<u8>(w >> 8));
  }
  dspWrite(reg: u8, val: u8): void {
    this.emit(0x8F); this.emit(reg); this.emit(0xF2); // MOV $F2, #reg
    this.emit(0x8F); this.emit(val); this.emit(0xF3); // MOV $F3, #val
  }
}

export function loadApuSoundtrack(spc: Spc700): void {
  spc.reset(0x0400);

  // 1) Populate S-DSP Sample Directory at page 0x20 ($2000): 4 instruments
  const instAddrs: StaticArray<u16> = [0x2100, 0x2200, 0x2300, 0x2400];
  let seed: u32 = 0x13572468;
  for (let inst: i32 = 0; inst < 4; inst++) {
    const base = unchecked(instAddrs[inst]);
    const dirOff = <u16>(0x2000 + inst * 4);
    unchecked(spc.aram[dirOff] = <u8>(base & 0xFF));
    unchecked(spc.aram[dirOff + 1] = <u8>(base >> 8));
    const loopAddr = base + 9;
    unchecked(spc.aram[dirOff + 2] = <u8>(loopAddr & 0xFF));
    unchecked(spc.aram[dirOff + 3] = <u8>(loopAddr >> 8));

    for (let blk: i32 = 0; blk < 4; blk++) {
      const filter = <u8>((inst + blk) & 3);
      const shift = <u8>(5 + ((inst + blk) & 3));
      seed = writeBrrBlock(spc.aram, base + <u16>(blk * 9), shift, filter, blk == 3, blk == 3, seed);
    }
  }

  // 2) Pitch table at $0300 (16 pitch entries x 2 bytes)
  const pitches: StaticArray<u16> = [
    0x0800, 0x0900, 0x0A10, 0x0B40, 0x0C80, 0x0E00, 0x0FC0, 0x1100,
    0x1300, 0x1520, 0x1780, 0x1A00, 0x1D00, 0x2000, 0x2400, 0x2800,
  ];
  for (let i: i32 = 0; i < 16; i++) {
    const pv = unchecked(pitches[i]);
    unchecked(spc.aram[0x0300 + i * 2] = <u8>(pv & 0xFF));
    unchecked(spc.aram[0x0300 + i * 2 + 1] = <u8>(pv >> 8));
  }

  // 3) Assemble SPC700 audio driver at $0400
  const asm = new AsmCursor(spc, 0x0400);

  asm.emit(0x20); // CLRP (Direct Page = $0000)
  asm.dspWrite(0x0C, 0x60); // MVOLL
  asm.dspWrite(0x1C, 0x60); // MVOLR
  asm.dspWrite(0x2C, 0x38); // EVOLL
  asm.dspWrite(0x3C, 0x38); // EVOLR
  asm.dspWrite(0x5D, 0x20); // DIR = $2000
  asm.dspWrite(0x6D, 0x60); // ESA = $6000
  asm.dspWrite(0x7D, 0x04); // EDL = 4 (8KB echo buffer)
  asm.dspWrite(0x0D, 0x2D); // EFB = 45
  asm.dspWrite(0x6C, 0x00); // FLG = 0 (unmuted, echo write on)
  asm.dspWrite(0x2D, 0x22); // PMON = voices 1 & 5
  asm.dspWrite(0x3D, 0x80); // NON = voice 7 (noise hi-hat)
  asm.dspWrite(0x4D, 0xFF); // EON = all 8 voices into echo!

  const firCoeffs: StaticArray<u8> = [64, 32, 16, 0xF8, 12, 0xFA, 4, 2];
  for (let t: i32 = 0; t < 8; t++) {
    asm.dspWrite(<u8>((t << 4) | 0x0F), unchecked(firCoeffs[t]));
  }

  for (let v: i32 = 0; v < 8; v++) {
    const vb = <u8>(v << 4);
    asm.dspWrite(vb | 0x00, <u8>(0x50 - v * 4)); // VOLL
    asm.dspWrite(vb | 0x01, <u8>(0x30 + v * 4)); // VOLR
    asm.dspWrite(vb | 0x02, <u8>((0x0800 + v * 0x180) & 0xFF)); // PITCHL
    asm.dspWrite(vb | 0x03, <u8>((0x0800 + v * 0x180) >> 8));   // PITCHH
    asm.dspWrite(vb | 0x04, <u8>(v & 3));        // SRCN
    asm.dspWrite(vb | 0x05, 0xEF);               // ADSR1 (enable ADSR, AR=15, DR=6)
    asm.dspWrite(vb | 0x06, 0x7A);               // ADSR2 (SL=3, SR=26)
  }

  asm.dspWrite(0x4C, 0xFF); // Key on all 8 voices

  asm.emit(0x8F); asm.emit(0x40); asm.emit(0x10); // MOV $10, #64
  asm.emit(0x8F); asm.emit(0x03); asm.emit(0x11); // MOV $11, #3

  const loopStart = asm.p;
  asm.emit(0xE4); asm.emit(0x11);             // MOV A, $11
  asm.emit(0x8D); asm.emit(0x13);             // MOV Y, #19
  asm.emit(0xCF);                             // MUL YA
  asm.emit(0x60);                             // CLRC
  asm.emit(0x88); asm.emit(0x07);             // ADC A, #7
  asm.emit(0xC4); asm.emit(0x11);             // MOV $11, A
  asm.emit(0x9F);                             // XCN A
  asm.emit(0x28); asm.emit(0x1E);             // AND A, #$1E
  asm.emit(0x5D);                             // MOV X, A

  asm.emit(0xE4); asm.emit(0x10);             // MOV A, $10
  asm.emit(0x28); asm.emit(0x07);             // AND A, #7
  asm.emit(0x1C); asm.emit(0x1C); asm.emit(0x1C); asm.emit(0x1C); // ASL A x4
  asm.emit(0x08); asm.emit(0x02);             // OR A, #2
  asm.emit(0xC5); asm.emit(0xF2); asm.emit(0x00); // MOV $00F2, A
  asm.emit(0xF5); asm.emit16(0x0300);         // MOV A, $0300+X
  asm.emit(0xC5); asm.emit(0xF3); asm.emit(0x00); // MOV $00F3, A

  asm.emit(0xE5); asm.emit(0xF2); asm.emit(0x00); // MOV A, $00F2
  asm.emit(0xBC);                             // INC A
  asm.emit(0xC5); asm.emit(0xF2); asm.emit(0x00); // MOV $00F2, A
  asm.emit(0x3D);                             // INC X
  asm.emit(0xF5); asm.emit16(0x0300);         // MOV A, $0300+X
  asm.emit(0xC5); asm.emit(0xF3); asm.emit(0x00); // MOV $00F3, A

  asm.emit(0xCD); asm.emit(0x05);             // MOV X, #5
  asm.emit(0x9E);                             // DIV YA, X
  asm.emit(0xC4); asm.emit(0x12);             // MOV $12, A
  asm.emit(0xE4); asm.emit(0x10);             // MOV A, $10
  asm.emit(0x28); asm.emit(0x03);             // AND A, #3
  asm.emit(0xD0); asm.emit(0x06);             // BNE +6
  asm.dspWrite(0x4C, 0x55);

  asm.emit(0x8D); asm.emit(0x40);             // MOV Y, #64
  asm.emit(0xFE); asm.emit(0xFE);             // DBNZ Y, -2

  asm.emit(0x6E); asm.emit(0x10);             // DBNZ $10, loopStart
  asm.emit(<u8>((<i32>loopStart - (<i32>asm.p + 1)) & 0xFF));

  asm.emit(0xFF);                             // STOP
}
