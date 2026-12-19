import "./abort";
import {
  encodeF32ByteStreamSplit,
  decodeF32ByteStreamSplit,
  encodeF64ByteStreamSplit,
  decodeF64ByteStreamSplit,
} from "./transpose";

const F32_COUNT: i32 = 1024 + 7; // Exercises both SIMD128 blocks and scalar tail
const F64_COUNT: i32 = 1024 + 5;

const f32In = new StaticArray<f32>(F32_COUNT);
const f32Split = new StaticArray<u8>(F32_COUNT * 4);
const f32Out = new StaticArray<f32>(F32_COUNT);

const f64In = new StaticArray<f64>(F64_COUNT);
const f64Split = new StaticArray<u8>(F64_COUNT * 8);
const f64Out = new StaticArray<f64>(F64_COUNT);

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function populateInputs(): void {
  let state: u64 = 0x517CC1B727220A95;
  for (let i: i32 = 0; i < F32_COUNT; i++) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    const base: f32 = 100.0 + <f32>(i & 63) * 0.25;
    const jitter: f32 = <f32>(<i32>(state & 0xFF) - 128) * 0.0001;
    unchecked((f32In[i] = base + jitter));
  }
  for (let i: i32 = 0; i < F64_COUNT; i++) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    const base: f64 = 1000.0 + <f64>(i % 25) * 1.5;
    const jitter: f64 = <f64>(<i32>(state & 0x3FF) - 512) * 1.0e-7;
    unchecked((f64In[i] = base + jitter));
  }
}

export function benchmark(): u64 {
  populateInputs();

  const f32InPtr = changetype<usize>(f32In);
  const f32SplitPtr = changetype<usize>(f32Split);
  const f32OutPtr = changetype<usize>(f32Out);

  const f64InPtr = changetype<usize>(f64In);
  const f64SplitPtr = changetype<usize>(f64Split);
  const f64OutPtr = changetype<usize>(f64Out);

  encodeF32ByteStreamSplit(f32InPtr, f32SplitPtr, F32_COUNT);
  decodeF32ByteStreamSplit(f32SplitPtr, f32OutPtr, F32_COUNT);

  encodeF64ByteStreamSplit(f64InPtr, f64SplitPtr, F64_COUNT);
  decodeF64ByteStreamSplit(f64SplitPtr, f64OutPtr, F64_COUNT);

  let h: u64 = 14695981039346656037;

  // Verify exact bit-for-bit f32 round-trip and count RLE transitions in exponent stream
  let f32ExpRuns: u64 = 1;
  let prevExp32: u8 = load<u8>(f32SplitPtr + <usize>(F32_COUNT * 3));
  for (let i: i32 = 0; i < F32_COUNT; i++) {
    const a = reinterpret<u32>(unchecked(f32In[i]));
    const b = reinterpret<u32>(unchecked(f32Out[i]));
    if (a != b) return 0xDEAD0001 | (<u64>i << 16);
    h = mix64(h, <u64>b);

    const expB = load<u8>(f32SplitPtr + <usize>(F32_COUNT * 3 + i));
    if (expB != prevExp32) {
      f32ExpRuns++;
      prevExp32 = expB;
    }
  }
  h = mix64(h, f32ExpRuns);

  // Verify exact bit-for-bit f64 round-trip and hash split byte streams
  let f64ExpRuns: u64 = 1;
  let prevExp64: u8 = load<u8>(f64SplitPtr + <usize>(F64_COUNT * 7));
  for (let i: i32 = 0; i < F64_COUNT; i++) {
    const a = reinterpret<u64>(unchecked(f64In[i]));
    const b = reinterpret<u64>(unchecked(f64Out[i]));
    if (a != b) return 0xDEAD0002 | (<u64>i << 16);
    h = mix64(h, b);

    const expB = load<u8>(f64SplitPtr + <usize>(F64_COUNT * 7 + i));
    if (expB != prevExp64) {
      f64ExpRuns++;
      prevExp64 = expB;
    }
  }
  h = mix64(h, f64ExpRuns);

  // Hash samples from every transposed byte stream
  for (let i: i32 = 0; i < F32_COUNT * 4; i += 17) {
    h = mix64(h, <u64>unchecked(f32Split[i]));
  }
  for (let i: i32 = 0; i < F64_COUNT * 8; i += 31) {
    h = mix64(h, <u64>unchecked(f64Split[i]));
  }

  return h;
}
