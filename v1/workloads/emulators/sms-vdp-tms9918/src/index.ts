import { loadSmsScene, updateSceneFrame } from "./scene";
import {
  FB_SIZE,
  SCREEN_H,
  beginFrame,
  collisionCount,
  endFrame,
  frameIrqCount,
  lineIrqCount,
  overflowCount,
  readData,
  readFb,
  readStatus,
  renderScanline,
  resetVdp,
  writeControl
} from "./vdp";

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function benchmark(): u64 {
  resetVdp();
  loadSmsScene();

  let h: u64 = 14695981039346656037;

  // Verify VRAM readback prefetch port logic
  writeControl(0x00);
  writeControl(0x38); // VRAM read at $3800
  for (let i: i32 = 0; i < 16; i++) {
    h = fnv64(h, <u64>readData());
  }

  for (let frame: i32 = 0; frame < 6; frame++) {
    updateSceneFrame(frame);
    beginFrame();
    for (let y: i32 = 0; y < SCREEN_H; y++) {
      renderScanline(y);
    }
    endFrame();

    const st = readStatus();
    h = fnv64(h, <u64>st);

    // Hash every 4th pixel of the 256x192 framebuffer each frame
    for (let i: i32 = 0; i < FB_SIZE; i += 4) {
      const packed: u64 =
        (<u64>readFb(i)) |
        (<u64>readFb(i + 1) << 8) |
        (<u64>readFb(i + 2) << 16) |
        (<u64>readFb(i + 3) << 24);
      h = fnv64(h, packed);
    }
  }

  if (collisionCount == 0 || overflowCount == 0 || frameIrqCount == 0 || lineIrqCount == 0) {
    unreachable();
  }

  h = fnv64(h, <u64>collisionCount);
  h = fnv64(h, <u64>overflowCount);
  h = fnv64(h, <u64>frameIrqCount);
  h = fnv64(h, <u64>lineIrqCount);
  return h;
}
