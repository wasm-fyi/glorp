// Sony S-DSP 8-voice audio processor: BRR playback, Gaussian pitch interpolation,
// ADSR/GAIN envelopes, pitch modulation (PMON), LFSR noise, and 8-tap FIR echo ring in 64KB ARAM.

import { clamp16, decodeBrrBlock, gaussianInterp } from "./brr_echo";

export const NUM_VOICES: i32 = 8;

export class Sdsp {
  regs: StaticArray<u8> = new StaticArray<u8>(128);

  // Per-voice playback state (flattened static arrays for zero GC & Wasm speed)
  brrAddr: StaticArray<u16> = new StaticArray<u16>(NUM_VOICES);
  brrBuf: StaticArray<i32> = new StaticArray<i32>(NUM_VOICES * 16);
  brrPrev: StaticArray<i32> = new StaticArray<i32>(NUM_VOICES * 2);
  brrHeader: StaticArray<u8> = new StaticArray<u8>(NUM_VOICES);
  sampleHist: StaticArray<i32> = new StaticArray<i32>(NUM_VOICES * 4);
  histPos: StaticArray<i32> = new StaticArray<i32>(NUM_VOICES);
  pitchCounter: StaticArray<u32> = new StaticArray<u32>(NUM_VOICES);
  envLevel: StaticArray<i32> = new StaticArray<i32>(NUM_VOICES);
  envState: StaticArray<i32> = new StaticArray<i32>(NUM_VOICES); // 0=off,1=attack,2=decay,3=sustain,4=release
  active: StaticArray<u8> = new StaticArray<u8>(NUM_VOICES);

  // 8-tap stereo echo FIR history rings
  echoHistL: StaticArray<i32> = new StaticArray<i32>(8);
  echoHistR: StaticArray<i32> = new StaticArray<i32>(8);
  echoHistPos: i32 = 0;
  echoOffset: u32 = 0;
  echoLen: u32 = 4;

  // Global LFSR noise & tick
  noiseLfsr: i32 = 0x4000;
  sampleCount: u32 = 0;

  reset(): void {
    memory.fill(changetype<usize>(this.regs), 0, 128);
    memory.fill(changetype<usize>(this.brrAddr), 0, NUM_VOICES * 2);
    memory.fill(changetype<usize>(this.brrBuf), 0, NUM_VOICES * 16 * 4);
    memory.fill(changetype<usize>(this.brrPrev), 0, NUM_VOICES * 2 * 4);
    memory.fill(changetype<usize>(this.brrHeader), 0, NUM_VOICES);
    memory.fill(changetype<usize>(this.sampleHist), 0, NUM_VOICES * 4 * 4);
    memory.fill(changetype<usize>(this.histPos), 0, NUM_VOICES * 4);
    memory.fill(changetype<usize>(this.pitchCounter), 0, NUM_VOICES * 4);
    memory.fill(changetype<usize>(this.envLevel), 0, NUM_VOICES * 4);
    memory.fill(changetype<usize>(this.envState), 0, NUM_VOICES * 4);
    memory.fill(changetype<usize>(this.active), 0, NUM_VOICES);
    memory.fill(changetype<usize>(this.echoHistL), 0, 8 * 4);
    memory.fill(changetype<usize>(this.echoHistR), 0, 8 * 4);
    this.echoHistPos = 0;
    this.echoOffset = 0;
    this.echoLen = 4;
    this.noiseLfsr = 0x4000;
    this.sampleCount = 0;
  }

  writeReg(addr: u8, val: u8, aram: StaticArray<u8>): void {
    const r = addr & 0x7F;
    unchecked(this.regs[r] = val);

    if (r == 0x4C) {
      // KON (Key On)
      for (let v: i32 = 0; v < NUM_VOICES; v++) {
        if ((<i32>val & (1 << v)) != 0) {
          this.keyOnVoice(v, aram);
        }
      }
    } else if (r == 0x5C) {
      // KOFF (Key Off)
      for (let v: i32 = 0; v < NUM_VOICES; v++) {
        if ((<i32>val & (1 << v)) != 0) {
          unchecked(this.envState[v] = 4); // Release
        }
      }
    }
  }

  keyOnVoice(v: i32, aram: StaticArray<u8>): void {
    const vBase = v << 4;
    const srcn = <u16>unchecked(this.regs[vBase + 0x04]);
    const dirBase = (<u16>unchecked(this.regs[0x5D])) << 8;
    const entryAddr = (dirBase + srcn * 4) & 0xFFFF;
    const startAddr = <u16>unchecked(aram[entryAddr]) | (<u16>unchecked(aram[(entryAddr + 1) & 0xFFFF]) << 8);

    unchecked(this.brrAddr[v] = startAddr);
    unchecked(this.brrPrev[v * 2] = 0);
    unchecked(this.brrPrev[v * 2 + 1] = 0);
    unchecked(this.pitchCounter[v] = 0);
    unchecked(this.histPos[v] = 0);
    for (let k: i32 = 0; k < 4; k++) {
      unchecked(this.sampleHist[v * 4 + k] = 0);
    }

    const hdr = decodeBrrBlock(aram, startAddr, this.brrBuf, v * 16, this.brrPrev, v * 2);
    unchecked(this.brrHeader[v] = hdr);
    unchecked(this.envLevel[v] = 0);
    unchecked(this.envState[v] = 1); // Attack
    unchecked(this.active[v] = 1);
  }

  advanceEnvelope(v: i32): i32 {
    const vBase = v << 4;
    const adsr1 = unchecked(this.regs[vBase + 0x05]);
    const adsr2 = unchecked(this.regs[vBase + 0x06]);
    const gain = unchecked(this.regs[vBase + 0x07]);
    let env = unchecked(this.envLevel[v]);
    let st = unchecked(this.envState[v]);

    if (st == 0) return 0;

    if (st == 4) {
      // Release (fixed -8 per step)
      env -= 16;
      if (env <= 0) {
        env = 0;
        st = 0;
        unchecked(this.active[v] = 0);
      }
    } else if ((adsr1 & 0x80) != 0) {
      // Hardware ADSR mode
      if (st == 1) {
        const ar = <i32>(adsr1 & 0x0F);
        const step = ar == 15 ? 1024 : (32 + ar * 24);
        env += step;
        if (env >= 2047) {
          env = 2047;
          st = 2; // Decay
        }
      } else if (st == 2) {
        const dr = <i32>((adsr1 >> 4) & 7);
        const sl = (<i32>((adsr2 >> 5) & 7) + 1) * 256;
        const step = 4 + dr * 6;
        env -= step;
        if (env <= sl) {
          env = sl;
          st = 3; // Sustain
        }
      } else {
        const sr = <i32>(adsr2 & 0x1F);
        if (sr < 31) {
          env -= (32 - sr) >> 2;
          if (env < 0) env = 0;
        }
      }
    } else {
      // Direct GAIN mode
      if ((gain & 0x80) == 0) {
        env = (<i32>(gain & 0x7F)) << 4;
      } else {
        const mode = (gain >> 5) & 3;
        const rate = <i32>(gain & 0x1F);
        if (mode == 0) env -= rate;
        else if (mode == 2) env += rate * 2;
        else env += 16;
        if (env < 0) env = 0;
        if (env > 2047) env = 2047;
      }
    }

    unchecked(this.envLevel[v] = env);
    unchecked(this.envState[v] = st);
    unchecked(this.regs[vBase + 0x08] = <u8>(env >> 4)); // ENVX
    return env;
  }

  // Step one 32kHz S-DSP frame across all 8 voices + 8-tap echo FIR filter; returns packed (L:i16, R:i16) in u32
  stepSample(aram: StaticArray<u8>): u32 {
    this.sampleCount++;

    // Update LFSR noise every 4 ticks
    if ((this.sampleCount & 3) == 0) {
      const bit = ((this.noiseLfsr ^ (this.noiseLfsr >> 1)) & 1);
      this.noiseLfsr = (this.noiseLfsr >> 1) | (bit << 14);
    }

    const pmon = unchecked(this.regs[0x2D]);
    const non = unchecked(this.regs[0x3D]);
    const eon = unchecked(this.regs[0x4D]);

    let mainL: i32 = 0;
    let mainR: i32 = 0;
    let echoInL: i32 = 0;
    let echoInR: i32 = 0;
    let prevVoiceOut: i32 = 0;

    for (let v: i32 = 0; v < NUM_VOICES; v++) {
      const vBase = v << 4;
      if (unchecked(this.active[v]) == 0) {
        prevVoiceOut = 0;
        continue;
      }

      const env = this.advanceEnvelope(v);
      let pitch = <i32>unchecked(this.regs[vBase + 0x02]) | (<i32>(unchecked(this.regs[vBase + 0x03]) & 0x3F) << 8);
      if (v > 0 && (<i32>pmon & (1 << v)) != 0) {
        pitch += ((prevVoiceOut >> 4) * pitch) >> 10;
        if (pitch < 0) pitch = 0;
        if (pitch > 0x3FFF) pitch = 0x3FFF;
      }

      let rawSample: i32;
      if ((<i32>non & (1 << v)) != 0) {
        rawSample = ((this.noiseLfsr & 0x4000) != 0 ? (this.noiseLfsr | ~0x7FFF) : this.noiseLfsr);
      } else {
        const pc = unchecked(this.pitchCounter[v]);
        const frac8 = <i32>((pc >> 4) & 0xFF);
        const hp = unchecked(this.histPos[v]);
        const s0 = unchecked(this.sampleHist[v * 4 + (hp & 3)]);
        const s1 = unchecked(this.sampleHist[v * 4 + ((hp - 1) & 3)]);
        const s2 = unchecked(this.sampleHist[v * 4 + ((hp - 2) & 3)]);
        const s3 = unchecked(this.sampleHist[v * 4 + ((hp - 3) & 3)]);
        rawSample = gaussianInterp(frac8, s3, s2, s1, s0);
      }

      const voiceOut = (rawSample * env) >> 11;
      prevVoiceOut = voiceOut;
      unchecked(this.regs[vBase + 0x09] = <u8>(voiceOut >> 8)); // OUTX

      const volL = <i32>(<i8>unchecked(this.regs[vBase + 0x00]));
      const volR = <i32>(<i8>unchecked(this.regs[vBase + 0x01]));
      const chL = (voiceOut * volL) >> 7;
      const chR = (voiceOut * volR) >> 7;
      mainL += chL;
      mainR += chR;

      if ((<i32>eon & (1 << v)) != 0) {
        echoInL += chL;
        echoInR += chR;
      }

      // Advance 12-bit fractional pitch counter + fetch new BRR samples when crossing 4096 boundary
      const oldPc = unchecked(this.pitchCounter[v]);
      const newPc = oldPc + <u32>pitch;
      const steps = <i32>((newPc >> 12) - (oldPc >> 12));
      unchecked(this.pitchCounter[v] = newPc & 0xFFFF);

      for (let st: i32 = 0; st < steps; st++) {
        const idxInBlk = <i32>((oldPc >> 12) + <u32>st + 1) & 15;
        if (idxInBlk == 0) {
          const hdr = unchecked(this.brrHeader[v]);
          if ((hdr & 1) != 0) {
            if ((hdr & 2) != 0) {
              const srcn = <u16>unchecked(this.regs[vBase + 0x04]);
              const dirBase = (<u16>unchecked(this.regs[0x5D])) << 8;
              const entryAddr = (dirBase + srcn * 4) & 0xFFFF;
              const loopAddr = <u16>unchecked(aram[(entryAddr + 2) & 0xFFFF]) |
                               (<u16>unchecked(aram[(entryAddr + 3) & 0xFFFF]) << 8);
              unchecked(this.brrAddr[v] = loopAddr);
            } else {
              unchecked(this.active[v] = 0);
              unchecked(this.envLevel[v] = 0);
              break;
            }
          } else {
            unchecked(this.brrAddr[v] = (this.brrAddr[v] + 9) & 0xFFFF);
          }
          const newHdr = decodeBrrBlock(aram, unchecked(this.brrAddr[v]), this.brrBuf, v * 16, this.brrPrev, v * 2);
          unchecked(this.brrHeader[v] = newHdr);
        }
        const nhp = (unchecked(this.histPos[v]) + 1) & 3;
        unchecked(this.histPos[v] = nhp);
        unchecked(this.sampleHist[v * 4 + nhp] = this.brrBuf[v * 16 + idxInBlk]);
      }
    }

    // 8-tap Echo FIR Filter in ARAM
    const esa = (<u32>unchecked(this.regs[0x6D])) << 8;
    const edl = <u32>(unchecked(this.regs[0x7D]) & 0x0F);
    const echoBytes = edl == 0 ? 4 : (edl << 11);
    const echoAddr = (esa + this.echoOffset) & 0xFFFF;

    const eL = <i32>(<i16>(<u16>unchecked(aram[echoAddr]) | (<u16>unchecked(aram[(echoAddr + 1) & 0xFFFF]) << 8)));
    const eR = <i32>(<i16>(<u16>unchecked(aram[(echoAddr + 2) & 0xFFFF]) | (<u16>unchecked(aram[(echoAddr + 3) & 0xFFFF]) << 8)));
    unchecked(this.echoHistL[this.echoHistPos] = eL >> 1);
    unchecked(this.echoHistR[this.echoHistPos] = eR >> 1);

    // Convolve 8 FIR taps using Wasm 2.0 SIMD i32x4 lanes (2 iterations x 4 taps)
    let firVecL = i32x4.splat(0);
    let firVecR = i32x4.splat(0);
    for (let t: i32 = 0; t < 8; t += 4) {
      const idx0 = (this.echoHistPos + t + 1) & 7;
      const idx1 = (this.echoHistPos + t + 2) & 7;
      const idx2 = (this.echoHistPos + t + 3) & 7;
      const idx3 = (this.echoHistPos + t + 4) & 7;

      const sL = i32x4(
        unchecked(this.echoHistL[idx0]),
        unchecked(this.echoHistL[idx1]),
        unchecked(this.echoHistL[idx2]),
        unchecked(this.echoHistL[idx3])
      );
      const sR = i32x4(
        unchecked(this.echoHistR[idx0]),
        unchecked(this.echoHistR[idx1]),
        unchecked(this.echoHistR[idx2]),
        unchecked(this.echoHistR[idx3])
      );
      const coeffs = i32x4(
        <i32>(<i8>unchecked(this.regs[((t + 0) << 4) | 0x0F])),
        <i32>(<i8>unchecked(this.regs[((t + 1) << 4) | 0x0F])),
        <i32>(<i8>unchecked(this.regs[((t + 2) << 4) | 0x0F])),
        <i32>(<i8>unchecked(this.regs[((t + 3) << 4) | 0x0F]))
      );
      firVecL = i32x4.add(firVecL, i32x4.mul(sL, coeffs));
      firVecR = i32x4.add(firVecR, i32x4.mul(sR, coeffs));
    }
    const firL = (
      i32x4.extract_lane(firVecL, 0) +
      i32x4.extract_lane(firVecL, 1) +
      i32x4.extract_lane(firVecL, 2) +
      i32x4.extract_lane(firVecL, 3)
    ) >> 6;
    const firR = (
      i32x4.extract_lane(firVecR, 0) +
      i32x4.extract_lane(firVecR, 1) +
      i32x4.extract_lane(firVecR, 2) +
      i32x4.extract_lane(firVecR, 3)
    ) >> 6;

    this.echoHistPos = (this.echoHistPos + 1) & 7;

    // Write echo feedback back into ARAM unless ECEN (FLG bit 5) is set
    if ((unchecked(this.regs[0x6C]) & 0x20) == 0) {
      const efb = <i32>(<i8>unchecked(this.regs[0x0D]));
      const fbL = clamp16(echoInL + ((firL * efb) >> 7)) & ~1;
      const fbR = clamp16(echoInR + ((firR * efb) >> 7)) & ~1;
      unchecked(aram[echoAddr] = <u8>(fbL & 0xFF));
      unchecked(aram[(echoAddr + 1) & 0xFFFF] = <u8>((fbL >> 8) & 0xFF));
      unchecked(aram[(echoAddr + 2) & 0xFFFF] = <u8>(fbR & 0xFF));
      unchecked(aram[(echoAddr + 3) & 0xFFFF] = <u8>((fbR >> 8) & 0xFF));
    }
    this.echoOffset = (this.echoOffset + 4) % echoBytes;

    // Mix master volume + echo volume
    const mvolL = <i32>(<i8>unchecked(this.regs[0x0C]));
    const mvolR = <i32>(<i8>unchecked(this.regs[0x1C]));
    const evolL = <i32>(<i8>unchecked(this.regs[0x2C]));
    const evolR = <i32>(<i8>unchecked(this.regs[0x3C]));

    const outL = clamp16(((mainL * mvolL) >> 7) + ((firL * evolL) >> 7));
    const outR = clamp16(((mainR * mvolR) >> 7) + ((firR * evolR) >> 7));
    return (<u32>(<u16>outL)) | ((<u32>(<u16>outR)) << 16);
  }
}
