import "./abort";
import {
  BLOCKS_X,
  BLOCKS_Y,
  CLEAN_PTR,
  DIR_PTR,
  DST_PTR,
  FRAME_H,
  FRAME_W,
  HIST8_PTR,
  PAD,
  SRC_PTR,
  STRIDE,
} from "./arena";
import { estimateBlockDirection } from "./direction";
import { computeFrameMseRelaxed, deringBlock } from "./dering";

@external("env", "mem64_archive_i32")
declare function mem64_archive_i32(dstOff64: u64, srcPtr: i32, count: i32): void;

@external("env", "mem64_hash_i32")
declare function mem64_hash_i32(off64: u64, count: i32, seed: u64): u64;

function mix64(h: u64, v: u64): u64 {
  let z = h ^ v;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

/**
 * Synthesizes a 64x64 video frame with sharp text strokes, diagonal line art,
 * and simulated DCT Gibbs ringing halos around high-contrast edges.
 */
function synthTextLineFrame(frameIdx: i32): void {
  for (let y: i32 = 0; y < FRAME_H; y++) {
    for (let x: i32 = 0; x < FRAME_W; x++) {
      let clean: i32 = 28 + ((x + y * 2) & 7);

      // Sharp horizontal & vertical "E" / "H" text strokes
      const inBox1 = x >= 8 && x < 28 && y >= 8 && y < 28;
      if (inBox1) {
        if (x < 12 || y < 12 || y >= 24 || (y >= 16 && y < 20 && x < 24)) {
          clean = 228;
        } else {
          clean = 24;
        }
      }

      // Diagonal 45-deg & 22.5-deg line art
      const d1 = abs(x - y - 4 + frameIdx * 2);
      const d2 = abs(2 * (y - 36) - (x - 16));
      if (x >= 32 && x < 60 && y >= 4 && y < 32 && d1 <= 1) {
        clean = 236;
      }
      if (x >= 10 && x < 56 && y >= 34 && y < 60 && d2 <= 2) {
        clean = 220;
      }

      store<i32>(CLEAN_PTR + <usize>((y * FRAME_W + x) << 2), clean);
    }
  }

  // Inject deterministic sinc-like Gibbs ringing oscillation near high-contrast edges
  for (let y: i32 = 0; y < FRAME_H; y++) {
    for (let x: i32 = 0; x < FRAME_W; x++) {
      const c = load<i32>(CLEAN_PTR + <usize>((y * FRAME_W + x) << 2));
      const left = x > 0 ? load<i32>(CLEAN_PTR + <usize>((y * FRAME_W + x - 1) << 2)) : c;
      const up = y > 0 ? load<i32>(CLEAN_PTR + <usize>(((y - 1) * FRAME_W + x) << 2)) : c;
      const l2 = x > 1 ? load<i32>(CLEAN_PTR + <usize>((y * FRAME_W + x - 2) << 2)) : c;
      const u2 = y > 1 ? load<i32>(CLEAN_PTR + <usize>(((y - 2) * FRAME_W + x) << 2)) : c;

      let ring: i32 = 0;
      if (abs(c - left) > 80 || abs(c - up) > 80) {
        ring = ((x + y + frameIdx) & 1) == 0 ? 18 : -18;
      } else if (abs(c - l2) > 80 || abs(c - u2) > 80) {
        ring = ((x + y + frameIdx) & 1) == 0 ? -11 : 11;
      }
      const noisy = max(0, min(255, c + ring));
      store<i32>(SRC_PTR + <usize>(((y + PAD) * STRIDE + (x + PAD)) << 2), noisy);
    }
  }

  // Extend border padding for 5x5 directional tap footprint
  for (let y: i32 = 0; y < FRAME_H; y++) {
    const sy = y + PAD;
    const lp = load<i32>(SRC_PTR + <usize>((sy * STRIDE + PAD) << 2));
    const rp = load<i32>(SRC_PTR + <usize>((sy * STRIDE + PAD + FRAME_W - 1) << 2));
    for (let p: i32 = 0; p < PAD; p++) {
      store<i32>(SRC_PTR + <usize>((sy * STRIDE + p) << 2), lp);
      store<i32>(SRC_PTR + <usize>((sy * STRIDE + PAD + FRAME_W + p) << 2), rp);
    }
  }
  for (let p: i32 = 0; p < PAD; p++) {
    const topOff = PAD * STRIDE;
    const botOff = (PAD + FRAME_H - 1) * STRIDE;
    for (let x: i32 = 0; x < STRIDE; x++) {
      store<i32>(SRC_PTR + <usize>((p * STRIDE + x) << 2), load<i32>(SRC_PTR + <usize>((topOff + x) << 2)));
      store<i32>(SRC_PTR + <usize>(((PAD + FRAME_H + p) * STRIDE + x) << 2), load<i32>(SRC_PTR + <usize>((botOff + x) << 2)));
    }
  }
}

export function benchmark(): u64 {
  let digest: u64 = 14695981039346656037;
  const totalPixels = FRAME_W * FRAME_H;
  const totalBlocks = BLOCKS_X * BLOCKS_Y;

  for (let pass: i32 = 0; pass < 3; pass++) {
    synthTextLineFrame(pass);

    for (let by: i32 = 0; by < BLOCKS_Y; by++) {
      for (let bx: i32 = 0; bx < BLOCKS_X; bx++) {
        estimateBlockDirection(bx, by);
      }
    }

    const priStrength = 22 + pass * 6;
    const secStrength = 10 + pass * 2;
    const damping = 4;

    for (let by: i32 = 0; by < BLOCKS_Y; by++) {
      for (let bx: i32 = 0; bx < BLOCKS_X; bx++) {
        deringBlock(bx, by, priStrength, secStrength, damping);
      }
    }

    const mse = computeFrameMseRelaxed(totalPixels);
    digest = mix64(digest, <u64><i64>(mse * <f32>10000.0));

    // Archive output pixels & 8-angle histograms in secondary memory64 space
    const dstOff64: u64 = <u64>pass * 32768;
    const histOff64: u64 = dstOff64 + 20480;
    mem64_archive_i32(dstOff64, <i32>DST_PTR, totalPixels);
    mem64_archive_i32(histOff64, <i32>HIST8_PTR, totalBlocks * 8);

    digest = mem64_hash_i32(dstOff64, totalPixels, digest);
    digest = mem64_hash_i32(histOff64, totalBlocks * 8, digest);

    for (let b: i32 = 0; b < totalBlocks; b++) {
      digest = mix64(digest, <u64>load<i32>(DIR_PTR + <usize>(b << 2)));
    }
  }

  return digest;
}
