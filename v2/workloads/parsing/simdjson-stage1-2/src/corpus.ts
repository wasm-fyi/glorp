import {
  JSON_BUF_CAP,
  JSON_BUF_PTR,
  QUERY_BUF_PTR,
  storeJsonByte,
} from "./buffers";

let gWritePos: i32 = 0;

export function writerReset(): void {
  gWritePos = 0;
}

export function writerLen(): i32 {
  return gWritePos;
}

export function writeAscii(s: string): void {
  const n = s.length;
  let p = gWritePos;
  for (let i = 0; i < n && p < JSON_BUF_CAP; i++) {
    storeJsonByte(p, <u8>s.charCodeAt(i));
    p++;
  }
  gWritePos = p;
}

export function writeInt(val: i32): void {
  let v = val;
  if (v < 0) {
    if (gWritePos < JSON_BUF_CAP) {
      storeJsonByte(gWritePos, 0x2D);
      gWritePos++;
    }
    v = -v;
  }
  if (v == 0) {
    if (gWritePos < JSON_BUF_CAP) {
      storeJsonByte(gWritePos, 0x30);
      gWritePos++;
    }
    return;
  }
  let start = gWritePos;
  while (v > 0 && gWritePos < JSON_BUF_CAP) {
    storeJsonByte(gWritePos, <u8>(0x30 + (v % 10)));
    gWritePos++;
    v = v / 10;
  }
  // Reverse digits in place
  let l = start;
  let r = gWritePos - 1;
  while (l < r) {
    const a = load<u8>(JSON_BUF_PTR + <usize>l);
    const b = load<u8>(JSON_BUF_PTR + <usize>r);
    store<u8>(JSON_BUF_PTR + <usize>l, b);
    store<u8>(JSON_BUF_PTR + <usize>r, a);
    l++;
    r--;
  }
}

export function writeQueryAscii(s: string): i32 {
  const n = s.length < 256 ? s.length : 256;
  for (let i = 0; i < n; i++) {
    store<u8>(QUERY_BUF_PTR + <usize>i, <u8>s.charCodeAt(i));
  }
  return n;
}

// Corpus 1: GeoJSON FeatureCollection (~14 KB)
// Exercises arrays of negative/positive floats, polygons, nested objects, booleans, nulls
export function buildGeoJsonDoc(featureCount: i32): i32 {
  writerReset();
  writeAscii("{\n  \"type\": \"FeatureCollection\",\n  \"crs\": {\"type\": \"name\", \"properties\": {\"name\": \"EPSG:4326\"}},\n  \"features\": [\n");
  for (let i = 0; i < featureCount; i++) {
    if (i > 0) writeAscii(",\n");
    const lon = -122 + (i % 15);
    const lat = 37 + (i % 11);
    writeAscii("    {\"type\":\"Feature\",\"id\":");
    writeInt(1000 + i);
    writeAscii(",\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[[");
    writeInt(lon); writeAscii("."); writeInt(125 + i * 7); writeAscii(",");
    writeInt(lat); writeAscii("."); writeInt(401 + i * 3); writeAscii("],[");
    writeInt(lon); writeAscii("."); writeInt(250 + i * 7); writeAscii(",");
    writeInt(lat); writeAscii("."); writeInt(401 + i * 3); writeAscii("],[");
    writeInt(lon); writeAscii("."); writeInt(250 + i * 7); writeAscii(",");
    writeInt(lat); writeAscii("."); writeInt(520 + i * 3); writeAscii("],[");
    writeInt(lon); writeAscii("."); writeInt(125 + i * 7); writeAscii(",");
    writeInt(lat); writeAscii("."); writeInt(401 + i * 3);
    writeAscii("]]]},\"properties\":{\"name\":\"sector_");
    writeInt(i);
    writeAscii("\",\"active\":");
    writeAscii((i & 1) == 0 ? "true" : "false");
    writeAscii(",\"elevation\":");
    writeInt((i * 37) - 420);
    writeAscii(",\"note\":");
    writeAscii((i % 3) == 0 ? "null" : "\"zone {alpha: [1,2,3]}\"");
    writeAscii("}}");
  }
  writeAscii("\n  ]\n}");
  return writerLen();
}

// Corpus 2: Social Feed JSON (~16 KB)
// Stresses Stage 1 quote-parity prefix-XOR & odd/even backslash escape runs (`\"`, `\\"`, `\\\"`),
// UTF-16 surrogate pair escapes (`\uD83D\uDE80`), and structural chars hidden inside strings!
export function buildSocialFeedDoc(statusCount: i32): i32 {
  writerReset();
  writeAscii("{\"search_metadata\":{\"count\":");
  writeInt(statusCount);
  writeAscii(",\"completed_in\":0.0425,\"next_results\":null},\"statuses\":[");
  for (let i = 0; i < statusCount; i++) {
    if (i > 0) writeAscii(",");
    writeAscii("{\"id\":");
    writeInt(900000 + i * 17);
    writeAscii(",\"text\":\"Status #");
    writeInt(i);
    writeAscii(": \\\"quoted {a:[1,2]}\\\" path=C:\\\\wasm\\\\bin\\\\ tail=\\\\\\\"ok\\\" emoji=\\uD83D\\uDE80 caf\\u00E9\\nline2\\tindented\"");
    writeAscii(",\"truncated\":false,\"retweet_count\":");
    writeInt((i * 13) % 500);
    writeAscii(",\"favorite_count\":");
    writeInt((i * 29) % 1200);
    writeAscii(",\"user\":{\"id\":");
    writeInt(5000 + (i % 19));
    writeAscii(",\"screen_name\":\"dev_wasm_");
    writeInt(i % 19);
    writeAscii("\",\"verified\":");
    writeAscii((i % 4) == 0 ? "true" : "false");
    writeAscii(",\"followers\":");
    writeInt(1000 + i * 83);
    writeAscii("},\"entities\":{\"hashtags\":[{\"text\":\"wasm2\"},{\"text\":\"simd128\"}],\"urls\":[]}}");
  }
  writeAscii("]}");
  return writerLen();
}

// Corpus 3: Distributed Tracing / Observability Telemetry (~14 KB)
// Exercises scientific notation floats, empty containers `{}`, `[]`, deep nesting, negative ints
export function buildTelemetryDoc(spanCount: i32): i32 {
  writerReset();
  writeAscii("{\"service\":\"edge-gateway\",\"version\":\"2.4.1\",\"metrics\":{\"p50\":1.25e-3,\"p99\":4.875e-2,\"errors\":0,\"empty_map\":{},\"empty_list\":[]},\"spans\":[");
  for (let i = 0; i < spanCount; i++) {
    if (i > 0) writeAscii(",");
    writeAscii("{\"trace_id\":\"tr-");
    writeInt(10000 + i);
    writeAscii("\",\"span_id\":");
    writeInt(i + 1);
    writeAscii(",\"parent_id\":");
    if (i == 0) writeAscii("null"); else writeInt(i);
    writeAscii(",\"duration_us\":");
    writeInt(120 + (i * 53) % 9000);
    writeAscii(",\"skew_ms\":-0.");
    writeInt(100 + (i % 899));
    writeAscii("e-1,\"ok\":");
    writeAscii((i % 7) != 0 ? "true" : "false");
    writeAscii(",\"tags\":{\"http.method\":\"POST\",\"http.status\":");
    writeInt((i % 7) != 0 ? 200 : 503);
    writeAscii(",\"region\":\"us-west-2\",\"retries\":[0,1,");
    writeInt(i % 5);
    writeAscii("]}}");
  }
  writeAscii("]}");
  return writerLen();
}
