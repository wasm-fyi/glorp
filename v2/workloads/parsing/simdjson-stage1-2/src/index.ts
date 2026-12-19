import "./abort";
import {
  STR_BUF_PTR,
  loadTape,
  loadNumPool,
} from "./buffers";
import {
  S1_OK,
  gStage1Count,
  gStage1Blocks,
  runStage1,
} from "./simd_stage1";
import {
  TAG_STRING,
  TAG_INT64,
  gTapeLen,
  tapeTag,
  tapePayload,
} from "./tape";
import {
  S2_OK,
  runStage2,
} from "./stage2";
import {
  fnvMixU64,
  queryJsonPointer,
  hashFullTape,
} from "./query";
import {
  writerReset,
  writerLen,
  writeAscii,
  writeQueryAscii,
  buildGeoJsonDoc,
  buildSocialFeedDoc,
  buildTelemetryDoc,
} from "./corpus";

function parseCurrentBuf(len: i32): i32 {
  const s1 = runStage1(len);
  if (s1 != S1_OK) return s1;
  return runStage2(len);
}

// KAT self-tests verifying:
// 1. Odd/even backslash escape runs (`\"` vs `\\"`), 64-byte boundary spanning quotes.
// 2. UTF-16 surrogate pair decoding (`\uD83D\uDE80` -> exact UTF-8 F0 9F 9A 80).
// 3. O(1) JSON Pointer navigation via backpatched jump pointers.
// 4. Strict RFC 8259 rejection of invalid JSON (unclosed string, trailing comma, leading zero `012`, bad atom `truex`).
function runSimdJsonKAT(): u64 {
  // Test 1: Escaped quotes, even backslashes before closing quote, surrogate pair emoji, quoted structurals
  writerReset();
  writeAscii("{\"pad\":\"0123456789abcdef0123456789abcdef0123456789abcdef01234567\\\\\",\"trap\":\"a\\\"{b:[1,2]}\\\"c\",\"rocket\":\"\\uD83D\\uDE80\",\"n\":-42}");
  let err = parseCurrentBuf(writerLen());
  if (err != S2_OK) return 0xDEAD0001;

  // Query "/rocket" and verify exact 4-byte UTF-8 sequence F0 9F 9A 80
  let qlen = writeQueryAscii("/rocket");
  let tidx = queryJsonPointer(qlen);
  if (tidx < 0 || tapeTag(loadTape(tidx)) != TAG_STRING) return 0xDEAD0002;
  const sOff = <i32>tapePayload(loadTape(tidx));
  const sLen = load<u32>(STR_BUF_PTR + <usize>sOff);
  if (sLen != 4) return 0xDEAD0003;
  const base = STR_BUF_PTR + <usize>(sOff + 4);
  if (load<u8>(base) != 0xF0 || load<u8>(base + 1) != 0x9F ||
      load<u8>(base + 2) != 0x9A || load<u8>(base + 3) != 0x80) {
    return 0xDEAD0004;
  }

  // Query "/n" and verify exact -42 i64
  qlen = writeQueryAscii("/n");
  tidx = queryJsonPointer(qlen);
  if (tidx < 0 || tapeTag(loadTape(tidx)) != TAG_INT64) return 0xDEAD0005;
  if (<i64>loadNumPool(<i32>tapePayload(loadTape(tidx))) != -42) return 0xDEAD0006;

  // Test 2: Negative KAT - unclosed string must fail Stage 1
  writerReset();
  writeAscii("{\"a\":\"unterminated}");
  if (parseCurrentBuf(writerLen()) == S2_OK) return 0xDEAD0007;

  // Test 3: Negative KAT - trailing comma must fail Stage 2
  writerReset();
  writeAscii("[1, 2, 3,]");
  if (parseCurrentBuf(writerLen()) == S2_OK) return 0xDEAD0008;

  // Test 4: Negative KAT - leading zero number `012` must fail Stage 2
  writerReset();
  writeAscii("{\"bad\":012}");
  if (parseCurrentBuf(writerLen()) == S2_OK) return 0xDEAD0009;

  // Test 5: Negative KAT - invalid atom `truex` must fail Stage 2
  writerReset();
  writeAscii("[truex]");
  if (parseCurrentBuf(writerLen()) == S2_OK) return 0xDEAD000A;

  return 0;
}

export function benchmark(): u64 {
  const katErr = runSimdJsonKAT();
  if (katErr != 0) return katErr;

  let h: u64 = 14695981039346656037;

  // 1. GeoJSON FeatureCollection (48 features ~ 12 KB) x 3 passes + JSON Pointer queries
  for (let pass = 0; pass < 3; pass++) {
    const len = buildGeoJsonDoc(48);
    const err = parseCurrentBuf(len);
    if (err != S2_OK) return 0xDEAD0100 | <u64>err;
    h = fnvMixU64(h, <u64>gStage1Count);
    h = fnvMixU64(h, <u64>gStage1Blocks);
    h = hashFullTape(h);

    const q1 = queryJsonPointer(writeQueryAscii("/features/23/properties/elevation"));
    const q2 = queryJsonPointer(writeQueryAscii("/features/47/geometry/coordinates/0/2/1"));
    if (q1 < 0 || q2 < 0) return 0xDEAD0110;
    h = fnvMixU64(h, loadTape(q1));
    h = fnvMixU64(h, loadTape(q2));
  }

  // 2. Social Feed with heavy escapes & surrogate pairs (42 statuses ~ 15 KB) x 3 passes
  for (let pass = 0; pass < 3; pass++) {
    const len = buildSocialFeedDoc(42);
    const err = parseCurrentBuf(len);
    if (err != S2_OK) return 0xDEAD0200 | <u64>err;
    h = fnvMixU64(h, <u64>gStage1Count);
    h = hashFullTape(h);

    const q1 = queryJsonPointer(writeQueryAscii("/statuses/19/user/screen_name"));
    const q2 = queryJsonPointer(writeQueryAscii("/statuses/41/favorite_count"));
    if (q1 < 0 || q2 < 0) return 0xDEAD0210;
    h = fnvMixU64(h, loadTape(q1));
    h = fnvMixU64(h, loadTape(q2));
  }

  // 3. Telemetry Spans with scientific notation & empty containers (48 spans ~ 11 KB) x 3 passes
  for (let pass = 0; pass < 3; pass++) {
    const len = buildTelemetryDoc(48);
    const err = parseCurrentBuf(len);
    if (err != S2_OK) return 0xDEAD0300 | <u64>err;
    h = fnvMixU64(h, <u64>gStage1Count);
    h = fnvMixU64(h, <u64>gTapeLen);
    h = hashFullTape(h);

    const q1 = queryJsonPointer(writeQueryAscii("/metrics/p99"));
    const q2 = queryJsonPointer(writeQueryAscii("/spans/35/tags/retries/2"));
    if (q1 < 0 || q2 < 0) return 0xDEAD0310;
    h = fnvMixU64(h, loadTape(q1));
    h = fnvMixU64(h, loadTape(q2));
  }

  return h;
}
