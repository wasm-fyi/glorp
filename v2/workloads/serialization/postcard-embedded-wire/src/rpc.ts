import { VarintCursor, satQuantizeI32, satQuantizeI64 } from "./varint";
import { cobsEncode, cobsDecode, crc16Ccitt } from "./cobs";

export const RPC_TELEMETRY: u8 = 0;
export const RPC_COMMAND: u8 = 1;
export const RPC_ACK: u8 = 2;
export const RPC_ERROR: u8 = 3;

export const MAX_SAMPLES: i32 = 8;
export const MAX_BLOB: i32 = 64;

export class RpcFrame {
  seq: u32 = 0;
  endpointHash: u32 = 0;
  kind: u8 = 0;

  // Telemetry payload
  timestampUs: u64 = 0;
  nodeId: i32 = 0;
  sampleCount: i32 = 0;
  sampleChan: StaticArray<u8> = new StaticArray<u8>(MAX_SAMPLES);
  sampleMv: StaticArray<i32> = new StaticArray<i32>(MAX_SAMPLES);
  sampleTempX100: StaticArray<i32> = new StaticArray<i32>(MAX_SAMPLES);
  hasStatus: StaticArray<u8> = new StaticArray<u8>(MAX_SAMPLES);
  sampleStatus: StaticArray<u32> = new StaticArray<u32>(MAX_SAMPLES);

  // Command payload
  cmdOp: u8 = 0;
  targetMask: u32 = 0;
  deadlineDeltaMs: i64 = 0;
  blobLen: i32 = 0;
  blob: StaticArray<u8> = new StaticArray<u8>(MAX_BLOB);

  // Ack / Error payload
  ackCode: u32 = 0;
  ackFlags: u32 = 0;
}

const gCursor = new VarintCursor();
const gRawScratch = new StaticArray<u8>(512);

export function buildSyntheticRpcFrame(frame: RpcFrame, idx: i32, rngState: u64): u64 {
  let s = rngState;
  s ^= s << 13;
  s ^= s >> 7;
  s ^= s << 17;

  frame.seq = <u32>(1000 + idx);
  frame.endpointHash = <u32>(0x811C9DC5 ^ (idx * 0x01000193));
  const mod = idx & 3;
  if (mod == 0 || mod == 1) {
    frame.kind = RPC_TELEMETRY;
    frame.timestampUs = 1734500000000 + <u64>idx * 5000 + (s & 0x3FF);
    frame.nodeId = (<i32>(s & 0xFF) - 128) * 17;
    const n = 3 + (idx % 5);
    frame.sampleCount = n;
    for (let k = 0; k < n; k++) {
      unchecked((frame.sampleChan[k] = <u8>((idx + k) & 7)));
      // Saturating float-to-int sensor conversion
      const rawV: f64 = <f64>(<i32>((s >> (k * 4)) & 0x3FF) - 512) * 0.125;
      const rawT: f64 = 22.5 + <f64>(<i32>((s >> (k * 3)) & 0x7F) - 40) * 0.15;
      unchecked((frame.sampleMv[k] = satQuantizeI32(rawV, 1000.0)));
      unchecked((frame.sampleTempX100[k] = satQuantizeI32(rawT, 100.0)));
      const hasSt: u8 = ((idx + k) & 1) == 0 ? 1 : 0;
      unchecked((frame.hasStatus[k] = hasSt));
      unchecked((frame.sampleStatus[k] = hasSt != 0 ? <u32>((s >> 12) & 0xFFFF) : 0));
    }
  } else if (mod == 2) {
    frame.kind = RPC_COMMAND;
    frame.cmdOp = <u8>(0x10 + (idx & 0x0F));
    frame.targetMask = <u32>(s & 0x00FFFFFF);
    const dt: f64 = <f64>(<i32>(s & 0x7FF) - 900) * 1.25;
    frame.deadlineDeltaMs = satQuantizeI64(dt, 10.0);
    const blen = 12 + (idx % 28);
    frame.blobLen = blen;
    for (let b = 0; b < blen; b++) {
      // Deliberately inject 0x00 bytes periodically to exercise COBS framing!
      const byteVal: u8 = (b % 5 == 0) ? 0 : <u8>((s + <u64>(b * 37)) & 0xFF);
      unchecked((frame.blob[b] = byteVal));
    }
  } else {
    frame.kind = (idx & 4) != 0 ? RPC_ERROR : RPC_ACK;
    frame.ackCode = <u32>(200 + (idx % 5) * 101);
    frame.ackFlags = <u32>((s >> 8) & 0x3FFF);
    const blen = 8 + (idx % 16);
    frame.blobLen = blen;
    for (let b = 0; b < blen; b++) {
      unchecked((frame.blob[b] = <u8>(0x61 + ((idx + b) % 26))));
    }
  }
  return s;
}

// Serializes frame -> Postcard bytes + CRC-16 -> COBS packet + trailing 0x00 delimiter
export function encodeRpcPacket(
  frame: RpcFrame,
  wireDst: usize,
  wireCap: i32
): i32 {
  const rawPtr = changetype<usize>(gRawScratch);
  const c = gCursor;
  c.init(rawPtr, 500);

  c.writeVarintU32(frame.seq);
  c.writeVarintU32(frame.endpointHash);
  c.writeU8(frame.kind);

  if (frame.kind == RPC_TELEMETRY) {
    c.writeVarintU64(frame.timestampUs);
    c.writeVarintI32(frame.nodeId);
    c.writeVarintU32(<u32>frame.sampleCount);
    for (let k = 0; k < frame.sampleCount; k++) {
      c.writeU8(unchecked(frame.sampleChan[k]));
      c.writeVarintI32(unchecked(frame.sampleMv[k]));
      c.writeVarintI32(unchecked(frame.sampleTempX100[k]));
      const hasSt = unchecked(frame.hasStatus[k]);
      c.writeU8(hasSt);
      if (hasSt != 0) {
        c.writeVarintU32(unchecked(frame.sampleStatus[k]));
      }
    }
  } else if (frame.kind == RPC_COMMAND) {
    c.writeU8(frame.cmdOp);
    c.writeVarintU32(frame.targetMask);
    c.writeVarintI64(frame.deadlineDeltaMs);
    c.writeBytes(changetype<usize>(frame.blob), frame.blobLen);
  } else {
    c.writeVarintU32(frame.ackCode);
    c.writeVarintU32(frame.ackFlags);
    c.writeBytes(changetype<usize>(frame.blob), frame.blobLen);
  }

  if (c.err) return -1;
  const payloadLen = c.pos;
  const crc = crc16Ccitt(rawPtr, payloadLen);
  store<u16>(rawPtr + <usize>payloadLen, crc);
  const totalRaw = payloadLen + 2;

  const cobsLen = cobsEncode(rawPtr, totalRaw, wireDst, wireCap - 1);
  if (cobsLen <= 0 || cobsLen + 1 > wireCap) return -1;
  store<u8>(wireDst + <usize>cobsLen, 0x00); // Packet delimiter
  return cobsLen + 1;
}

// Decodes a single COBS packet (without the trailing 0x00 delimiter) into outFrame
export function decodeRpcPacket(
  cobsPtr: usize,
  cobsLen: i32,
  outFrame: RpcFrame
): bool {
  const rawPtr = changetype<usize>(gRawScratch);
  const rawLen = cobsDecode(cobsPtr, cobsLen, rawPtr, 512);
  if (rawLen < 5) return false;

  const payloadLen = rawLen - 2;
  const expectedCrc = load<u16>(rawPtr + <usize>payloadLen);
  const actualCrc = crc16Ccitt(rawPtr, payloadLen);
  if (expectedCrc != actualCrc) return false;

  const c = gCursor;
  c.init(rawPtr, payloadLen);

  outFrame.seq = c.readVarintU32();
  outFrame.endpointHash = c.readVarintU32();
  outFrame.kind = c.readU8();
  if (c.err) return false;

  if (outFrame.kind == RPC_TELEMETRY) {
    outFrame.timestampUs = c.readVarintU64();
    outFrame.nodeId = c.readVarintI32();
    const n = <i32>c.readVarintU32();
    if (c.err || n < 0 || n > MAX_SAMPLES) return false;
    outFrame.sampleCount = n;
    for (let k = 0; k < n; k++) {
      unchecked((outFrame.sampleChan[k] = c.readU8()));
      unchecked((outFrame.sampleMv[k] = c.readVarintI32()));
      unchecked((outFrame.sampleTempX100[k] = c.readVarintI32()));
      const hasSt = c.readU8();
      unchecked((outFrame.hasStatus[k] = hasSt));
      if (hasSt != 0) {
        unchecked((outFrame.sampleStatus[k] = c.readVarintU32()));
      } else {
        unchecked((outFrame.sampleStatus[k] = 0));
      }
      if (c.err) return false;
    }
  } else if (outFrame.kind == RPC_COMMAND) {
    outFrame.cmdOp = c.readU8();
    outFrame.targetMask = c.readVarintU32();
    outFrame.deadlineDeltaMs = c.readVarintI64();
    const blen = <i32>c.readVarintU32();
    if (c.err || blen < 0 || blen > MAX_BLOB || c.pos + blen > payloadLen) return false;
    outFrame.blobLen = blen;
    if (blen > 0) {
      memory.copy(changetype<usize>(outFrame.blob), rawPtr + <usize>c.pos, <usize>blen);
      c.pos += blen;
    }
  } else if (outFrame.kind == RPC_ACK || outFrame.kind == RPC_ERROR) {
    outFrame.ackCode = c.readVarintU32();
    outFrame.ackFlags = c.readVarintU32();
    const blen = <i32>c.readVarintU32();
    if (c.err || blen < 0 || blen > MAX_BLOB || c.pos + blen > payloadLen) return false;
    outFrame.blobLen = blen;
    if (blen > 0) {
      memory.copy(changetype<usize>(outFrame.blob), rawPtr + <usize>c.pos, <usize>blen);
      c.pos += blen;
    }
  } else {
    return false;
  }

  return !c.err && c.pos == payloadLen;
}
