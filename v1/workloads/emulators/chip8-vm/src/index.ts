import {
  FB_SIZE,
  PROG_BASE,
  delayTimer,
  halted,
  pc,
  readFb,
  readRam,
  readV,
  regI,
  resetCpu,
  setKey,
  soundTimer,
  stepCpu,
  tickTimers,
  totalCollisions,
  totalCycles,
  totalDraws,
  writeRam
} from "./cpu";

// Addresses for subroutines and data tables inside Chip-8 4KB RAM
const SUB_ALU_SUITE: i32 = 0x280;
const SUB_DRAW_SPRITE_GRID: i32 = 0x2E0;
const SUB_BCD_SCOREBOARD: i32 = 0x340;
const SUB_MEM_SCRAMBLE: i32 = 0x3A0;

const DATA_SPRITE_SHIP: i32 = 0x400;   // 6 bytes
const DATA_SPRITE_DIAMOND: i32 = 0x410; // 5 bytes
const DATA_BCD_BUF: i32 = 0x420;       // 3 bytes
const DATA_SAVE_BUF: i32 = 0x430;      // 16 bytes
const DATA_RESULTS: i32 = 0x450;       // 16 bytes

@inline
function emit16(addr: i32, op: u16): i32 {
  writeRam(addr, <u8>((op >> 8) & 0xFF));
  writeRam(addr + 1, <u8>(op & 0xFF));
  return addr + 2;
}

function loadEmbeddedProgram(): void {
  // ---- Sprite bitmaps ----
  // 8x6 spaceship sprite at 0x400
  writeRam(DATA_SPRITE_SHIP + 0, 0x18);
  writeRam(DATA_SPRITE_SHIP + 1, 0x3C);
  writeRam(DATA_SPRITE_SHIP + 2, 0x7E);
  writeRam(DATA_SPRITE_SHIP + 3, 0xDB);
  writeRam(DATA_SPRITE_SHIP + 4, 0xFF);
  writeRam(DATA_SPRITE_SHIP + 5, 0x24);

  // 8x5 diamond sprite at 0x410
  writeRam(DATA_SPRITE_DIAMOND + 0, 0x18);
  writeRam(DATA_SPRITE_DIAMOND + 1, 0x3C);
  writeRam(DATA_SPRITE_DIAMOND + 2, 0x7E);
  writeRam(DATA_SPRITE_DIAMOND + 3, 0x3C);
  writeRam(DATA_SPRITE_DIAMOND + 4, 0x18);

  // ---- Main program at 0x200 ----
  let a = PROG_BASE;
  a = emit16(a, 0x00E0); // CLS
  a = emit16(a, 0x6A00); // VA = 0 (frame counter)
  a = emit16(a, 0x6B10); // VB = 16 (total outer iterations)
  a = emit16(a, 0x6C05); // VC = 5 (seed accumulator)
  a = emit16(a, 0x6D00); // VD = 0 (collision counter)

  const mainLoop = a;    // 0x20A
  a = emit16(a, 0x6008); // V0 = 8
  a = emit16(a, 0xF015); // LD DT, V0
  a = emit16(a, 0xF018); // LD ST, V0

  // Call nested ALU arithmetic suite (modifies V0..V7, updates VC)
  a = emit16(a, <u16>(0x2000 | SUB_ALU_SUITE));

  // Call sprite grid blitting subroutine (XOR draws + VF collisions)
  a = emit16(a, <u16>(0x2000 | SUB_DRAW_SPRITE_GRID));

  // If VF == 1 (collision happened), increment VD
  a = emit16(a, 0x4F01); // SNE VF, 1
  a = emit16(a, 0x7D01); // ADD VD, 1

  // Call BCD conversion & font digit rendering subroutine
  a = emit16(a, <u16>(0x2000 | SUB_BCD_SCOREBOARD));

  // Call bulk register save/load + ADD I, Vx memory exerciser
  a = emit16(a, <u16>(0x2000 | SUB_MEM_SCRAMBLE));

  // Keypad check (SKP/SKNP): vary VC depending on key (VA & 0x0F)
  a = emit16(a, 0x80A0); // LD V0, VA
  a = emit16(a, 0xE09E); // SKP V0
  a = emit16(a, 0x7C03); // ADD VC, 3
  a = emit16(a, 0xE0A1); // SKNP V0
  a = emit16(a, 0x7C07); // ADD VC, 7

  // Read delay timer back into V1 and fold into VC
  a = emit16(a, 0xF107); // LD V1, DT
  a = emit16(a, 0x8C13); // XOR VC, V1

  // Advance loop counter VA; stop when VA == VB
  a = emit16(a, 0x7A01); // ADD VA, 1
  a = emit16(a, 0x5AB0); // SE VA, VB
  a = emit16(a, <u16>(0x1000 | mainLoop)); // JP mainLoop

  // Store final registers V0..VD into DATA_RESULTS and halt
  a = emit16(a, <u16>(0xA000 | DATA_RESULTS));
  a = emit16(a, 0xFD55); // LD [I], VD (stores V0..VD)
  a = emit16(a, 0x00FD); // HALT

  // ---- Subroutine 1: ALU arithmetic suite at 0x280 ----
  a = SUB_ALU_SUITE;
  a = emit16(a, 0xC0FF); // RND V0, 0xFF
  a = emit16(a, 0xC17F); // RND V1, 0x7F
  a = emit16(a, 0x8200); // LD V2, V0
  a = emit16(a, 0x8211); // OR V2, V1
  a = emit16(a, 0x8300); // LD V3, V0
  a = emit16(a, 0x8312); // AND V3, V1
  a = emit16(a, 0x8420); // LD V4, V2
  a = emit16(a, 0x8433); // XOR V4, V3
  a = emit16(a, 0x84C4); // ADD V4, VC (with VF carry)
  a = emit16(a, 0x8540); // LD V5, V4
  a = emit16(a, 0x85F4); // ADD V5, VF
  a = emit16(a, 0x8515); // SUB V5, V1 (VF = !borrow)
  a = emit16(a, 0x8650); // LD V6, V5
  a = emit16(a, 0x8606); // SHR V6
  a = emit16(a, 0x8760); // LD V7, V6
  a = emit16(a, 0x870E); // SHL V7
  a = emit16(a, 0x8727); // SUBN V7, V2 (V7 = V2 - V7)
  a = emit16(a, 0x9700); // SNE V7, V0
  a = emit16(a, 0x7711); // ADD V7, 0x11
  a = emit16(a, 0x8C74); // ADD VC, V7
  a = emit16(a, 0x00EE); // RET

  // ---- Subroutine 2: Sprite XOR drawing & collision pattern at 0x2E0 ----
  a = SUB_DRAW_SPRITE_GRID;
  // Save V0..V4 to DATA_SAVE_BUF before drawing
  a = emit16(a, <u16>(0xA000 | DATA_SAVE_BUF));
  a = emit16(a, 0xF455); // LD [I], V4

  // Compute starting (X, Y) from frame VA and accumulator VC
  a = emit16(a, 0x80A0); // LD V0, VA
  a = emit16(a, 0x800E); // SHL V0 (x2)
  a = emit16(a, 0x800E); // SHL V0 (x4)
  a = emit16(a, 0x81C0); // LD V1, VC
  a = emit16(a, 0x621F); // V2 = 0x1F
  a = emit16(a, 0x8122); // AND V1, V2 (y in 0..31)

  // Draw spaceship sprite twice with slight offset to intentionally exercise collisions
  a = emit16(a, <u16>(0xA000 | DATA_SPRITE_SHIP));
  a = emit16(a, 0xD016); // DRW V0, V1, 6
  a = emit16(a, 0x83F0); // LD V3, VF (record collision)
  a = emit16(a, 0x7003); // ADD V0, 3
  a = emit16(a, 0x7102); // ADD V1, 2
  a = emit16(a, <u16>(0xA000 | DATA_SPRITE_DIAMOND));
  a = emit16(a, 0xD015); // DRW V0, V1, 5
  a = emit16(a, 0x83F1); // OR V3, VF

  // Draw a third overlapping sprite shifted across screen boundary (wrap-around test)
  a = emit16(a, 0x703A); // ADD V0, 58 (wraps around 64px width)
  a = emit16(a, 0x711D); // ADD V1, 29 (wraps around 32px height)
  a = emit16(a, <u16>(0xA000 | DATA_SPRITE_SHIP));
  a = emit16(a, 0xD016); // DRW V0, V1, 6
  a = emit16(a, 0x8F31); // OR VF, V3

  // Restore V0..V4 (preserve VF)
  a = emit16(a, 0x88F0); // LD V8, VF
  a = emit16(a, <u16>(0xA000 | DATA_SAVE_BUF));
  a = emit16(a, 0xF465); // LD V4, [I]
  a = emit16(a, 0x8F80); // LD VF, V8
  a = emit16(a, 0x00EE); // RET

  // ---- Subroutine 3: BCD conversion & hexadecimal font glyph blitting at 0x340 ----
  a = SUB_BCD_SCOREBOARD;
  // Convert VC to 3 decimal BCD digits in RAM[DATA_BCD_BUF..+2]
  a = emit16(a, <u16>(0xA000 | DATA_BCD_BUF));
  a = emit16(a, 0xFC33); // LD B, VC
  a = emit16(a, 0xF265); // LD V2, [I] -> V0=hundreds, V1=tens, V2=ones

  // Draw the 3 BCD digits along top-right scoreboard area (x=44, 50, 56; y=2 + (VA & 7))
  a = emit16(a, 0x84A0); // LD V4, VA
  a = emit16(a, 0x6507); // V5 = 7
  a = emit16(a, 0x8452); // AND V4, V5
  a = emit16(a, 0x7402); // ADD V4, 2 (y coord)

  a = emit16(a, 0x632C); // V3 = 44 (x coord)
  a = emit16(a, 0xF029); // LD F, V0
  a = emit16(a, 0xD345); // DRW V3, V4, 5

  a = emit16(a, 0x7306); // V3 += 6 (50)
  a = emit16(a, 0xF129); // LD F, V1
  a = emit16(a, 0xD345); // DRW V3, V4, 5

  a = emit16(a, 0x7306); // V3 += 6 (56)
  a = emit16(a, 0xF229); // LD F, V2
  a = emit16(a, 0xD345); // DRW V3, V4, 5

  a = emit16(a, 0x00EE); // RET

  // ---- Subroutine 4: Indexed memory + computed jump Bnnn test at 0x3A0 ----
  a = SUB_MEM_SCRAMBLE;
  // Use VA & 3 * 2 as V0 offset for Bnnn jump table!
  a = emit16(a, 0x80A0); // LD V0, VA
  a = emit16(a, 0x6103); // V1 = 3
  a = emit16(a, 0x8012); // AND V0, V1
  a = emit16(a, 0x800E); // SHL V0 (0, 2, 4, or 6)
  const jumpTableBase = a + 2;
  a = emit16(a, <u16>(0xB000 | jumpTableBase)); // JP V0, jumpTableBase

  // 4 single-instruction jump table slots (each 2 bytes), falling through to merge
  a = emit16(a, 0x7C11); // slot 0: ADD VC, 0x11
  a = emit16(a, 0x7C23); // slot 1: ADD VC, 0x23
  a = emit16(a, 0x7C37); // slot 2: ADD VC, 0x37
  a = emit16(a, 0x7C4D); // slot 3: ADD VC, 0x4D

  // Store V0..V3 at DATA_SAVE_BUF + (VA & 7) via ADD I, Vx
  a = emit16(a, <u16>(0xA000 | DATA_SAVE_BUF));
  a = emit16(a, 0x80A0); // LD V0, VA
  a = emit16(a, 0x6107); // V1 = 7
  a = emit16(a, 0x8012); // AND V0, V1
  a = emit16(a, 0xF01E); // ADD I, V0
  a = emit16(a, 0xF355); // LD [I], V3
  a = emit16(a, 0xF365); // LD V3, [I]
  a = emit16(a, 0x8C33); // XOR VC, V3
  a = emit16(a, 0x00EE); // RET
}

@inline
function mix64(h: u64, x: u64): u64 {
  h ^= x;
  h *= 0x100000001b3;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

export function benchmark(): u64 {
  let digest: u64 = 0xcbf29ce484222325;

  // Execute 4 deterministic VM runs with distinct PRNG seeds and virtual keypad patterns
  for (let run: u32 = 0; run < 4; run++) {
    const seed: u32 = 0x5A17C801 ^ (run * 0x9E3779B9);
    resetCpu(seed);
    loadEmbeddedProgram();

    // Pre-set deterministic keypad states for Ex9E / ExA1 checks
    for (let k: i32 = 0; k < 16; k++) {
      const pressed: u8 = (((k + <i32>run) & 2) == 0) ? 1 : 0;
      setKey(k, pressed);
    }

    let step: u32 = 0;
    while (!halted && step < 12000) {
      stepCpu();
      if ((step & 15) == 15) {
        tickTimers();
      }
      step += 1;
    }

    // Hash entire 64x32 framebuffer (packed 8 pixels per byte -> 256 bytes)
    for (let i: i32 = 0; i < FB_SIZE; i += 8) {
      let packed: u64 = 0;
      for (let b: i32 = 0; b < 8; b++) {
        packed = (packed << 1) | <u64>readFb(i + b);
      }
      digest = mix64(digest, packed);
    }

    // Hash all 16 V registers, I, PC, timers, and execution telemetry
    for (let r: i32 = 0; r < 16; r++) {
      digest = mix64(digest, (<u64>r << 8) | <u64>readV(r));
    }
    digest = mix64(digest, (<u64>regI << 16) | <u64>pc);
    digest = mix64(digest, (<u64>delayTimer << 8) | <u64>soundTimer);
    digest = mix64(digest, (<u64>totalCycles << 32) | (<u64>totalDraws << 16) | <u64>totalCollisions);

    // Hash workspace RAM (BCD buffer, register save area, and final results)
    for (let addr: i32 = 0x420; addr < 0x460; addr++) {
      digest = mix64(digest, <u64>readRam(addr));
    }
  }

  return digest;
}
