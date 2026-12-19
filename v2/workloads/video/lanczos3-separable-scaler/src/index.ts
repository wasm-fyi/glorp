import "./abort";
import { buildLanczos3Bank, cosD, H_BANK_F32, H_BANK_Q14, PHASES, sinD, TAPS, V_BANK_F32 } from "./tables";
import { quantizeRGBA8, resampleHorizontalRGBA, resampleVerticalRGBA } from "./scaler";

const SRC_W: i32 = 192;
const SRC_H: i32 = 108;
const UP_W: i32 = 320;
const UP_H: i32 = 180;
const DN_W: i32 = 240;
const DN_H: i32 = 135;

// Static memory.data buffers (16-byte aligned, zero imports, 100% idempotent)
const BUF_SRC: usize = memory.data(SRC_W * SRC_H * 16);
const BUF_MID: usize = memory.data(UP_W * UP_H * 16);
const BUF_UP: usize = memory.data(UP_W * UP_H * 16);
const BUF_DN: usize = memory.data(DN_W * DN_H * 16);
const BUF_STAGE: usize = memory.data(DN_W * DN_H * 16);
const BUF_OUT8: usize = memory.data(DN_W * DN_H * 4);

function synthesizeTestFrame(): void {
  for (let y: i32 = 0; y < SRC_H; y++) {
    const ny: f64 = (<f64>y + 0.5) / <f64>SRC_H;
    for (let x: i32 = 0; x < SRC_W; x++) {
      const nx: f64 = (<f64>x + 0.5) / <f64>SRC_W;

      // Zone-plate chirp + color bars + flat reference grey square
      const cx = nx - 0.5;
      const cy = (ny - 0.5) * (<f64>SRC_H / <f64>SRC_W);
      const r2 = cx * cx + cy * cy;
      const zone = 0.5 + 0.45 * sinD(r2 * 420.0);

      let r: f32 = <f32>zone;
      let g: f32 = <f32>(0.5 + 0.45 * cosD(r2 * 390.0));
      let b: f32 = <f32>(0.25 + 0.65 * (1.0 - ny));

      // Top SMPTE color bar strip
      if (y < 20) {
        const bar = (x * 7) / SRC_W;
        r = (bar & 2) != 0 ? <f32>0.85 : <f32>0.12;
        g = (bar & 4) != 0 ? <f32>0.85 : <f32>0.12;
        b = (bar & 1) != 0 ? <f32>0.85 : <f32>0.12;
      }

      // Flat neutral grey DC preservation check box in bottom-left
      if (x >= 12 && x < 44 && y >= 72 && y < 96) {
        r = 0.5;
        g = 0.5;
        b = 0.5;
      }

      const off = BUF_SRC + <usize>((y * SRC_W + x) * 16);
      store<f32>(off + 0, r);
      store<f32>(off + 4, g);
      store<f32>(off + 8, b);
      store<f32>(off + 12, 1.0);
    }
  }
}

export function benchmark(): u64 {
  synthesizeTestFrame();

  // Pass 1: Upscale 192x108 -> 320x180 (cutoffScale = 1.0)
  buildLanczos3Bank(H_BANK_F32, H_BANK_Q14, 1.0);
  buildLanczos3Bank(V_BANK_F32, 0, 1.0);
  resampleHorizontalRGBA(BUF_SRC, SRC_W, SRC_H, BUF_MID, UP_W, H_BANK_F32);
  resampleVerticalRGBA(BUF_MID, UP_W, SRC_H, BUF_UP, UP_H, V_BANK_F32);

  // Pass 2: Downscale 320x180 -> 240x135 (anti-aliasing cutoffScale = 0.75)
  buildLanczos3Bank(H_BANK_F32, H_BANK_Q14, 0.75);
  buildLanczos3Bank(V_BANK_F32, 0, 0.75);
  resampleHorizontalRGBA(BUF_UP, UP_W, UP_H, BUF_MID, DN_W, H_BANK_F32);
  resampleVerticalRGBA(BUF_MID, DN_W, UP_H, BUF_DN, DN_H, V_BANK_F32);

  // Bulk-memory stage copy + RGBA8 saturating quantization
  memory.copy(BUF_STAGE, BUF_DN, <usize>(DN_W * DN_H * 16));
  quantizeRGBA8(BUF_STAGE, BUF_OUT8, DN_W * DN_H);

  // Check DC preservation inside neutral grey patch center (around x=35, y=105 in 240x135)
  const chk = BUF_OUT8 + <usize>((105 * DN_W + 35) * 4);
  const dcR = load<u8>(chk);
  if (dcR < 120 || dcR > 136) {
    return 0xDEAD0001;
  }

  // Sign-extended Q14 polyphase tap sum check (exercises i32.load16_s)
  let q14Sig: i64 = 0;
  for (let i: i32 = 0; i < PHASES * TAPS; i++) {
    q14Sig += <i64>load<i16>(H_BANK_Q14 + <usize>(i * 2));
  }

  let h: u64 = 14695981039346656037 ^ <u64>q14Sig;
  h *= 1099511628211;
  const totalPixels = DN_W * DN_H;
  for (let i: i32 = 0; i < totalPixels; i++) {
    const w = load<u32>(BUF_OUT8 + <usize>(i * 4));
    h ^= <u64>w;
    h *= 1099511628211;
  }
  return h;
}
