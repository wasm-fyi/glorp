import "./abort";
import { C54xCpu, DATA_WORDS } from "./c54x_state";
import { stepC54x } from "./c54x_exec";
import {
  loadFirProgram,
  loadFftProgram,
  loadViterbiProgram,
} from "./dsp_programs";

const g_cpu = new C54xCpu();

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function runAndDigest(cpu: C54xCpu, outBase: i32, outLen: i32, maxCycles: i32): u64 {
  for (let c: i32 = 0; c < maxCycles; c++) {
    stepC54x(cpu);
    if (cpu.halted) break;
  }

  let h: u64 = 0xCBF29CE484222325;
  h = mix64(h, <u64>cpu.accA);
  h = mix64(h, <u64>cpu.accB);
  h = mix64(h, <u64>cpu.trn);
  h = mix64(h, <u64>cpu.st0);
  h = mix64(h, <u64>cpu.st1);
  h = mix64(h, cpu.cycles);
  h = mix64(h, cpu.macOps);
  h = mix64(h, cpu.acsOps);
  for (let i: i32 = 0; i < 8; i++) {
    h = mix64(h, <u64>unchecked(cpu.ar[i]));
  }
  for (let i: i32 = 0; i < outLen; i++) {
    h = mix64(h, <u64>cpu.readData(<u16>((outBase + i) & (DATA_WORDS - 1))));
  }
  return h;
}

export function benchmark(): u64 {
  let total: u64 = 0x9E3779B97F4A7C15;
  const seeds: StaticArray<u32> = [0xC541CAFE, 0x5409BEEF];

  for (let s: i32 = 0; s < 2; s++) {
    const seed = unchecked(seeds[s]);

    loadFirProgram(g_cpu, seed);
    total = mix64(total, runAndDigest(g_cpu, 0x0400, 128, 50000));

    loadFftProgram(g_cpu, seed);
    total = mix64(total, runAndDigest(g_cpu, 0x0800, 64, 50000));

    loadViterbiProgram(g_cpu, seed);
    total = mix64(total, runAndDigest(g_cpu, 0x0A00, 64, 50000));
    total = mix64(total, runAndDigest(g_cpu, 0x0B00, 64, 10));
  }

  return total;
}
