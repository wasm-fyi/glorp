import "./abort";
import { zigzag32, unzigzag32, zigzag64, unzigzag64, satQuantizeI32 } from "./varint";
import { cobsEncode, cobsDecode } from "./cobs";
import {
  RpcFrame,
  RPC_TELEMETRY,
  RPC_COMMAND,
  buildSyntheticRpcFrame,
  encodeRpcPacket,
  decodeRpcPacket,
} from "./rpc";

const WIRE_CAP: i32 = 32768;
const PACKET_COUNT: i32 = 128;

const gWireBuf = new StaticArray<u8>(WIRE_CAP);
const gKatIn = new StaticArray<u8>(300);
const gKatEnc = new StaticArray<u8>(320);
const gKatDec = new StaticArray<u8>(300);
const gEdgeFloats = new StaticArray<f64>(4);

const gTxFrame = new RpcFrame();
const gRxFrame = new RpcFrame();

@inline
function fnv1a64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function runKAT(): u64 {
  // 1. ZigZag edge vectors
  if (zigzag32(0) != 0 || zigzag32(-1) != 1 || zigzag32(1) != 2) return 0xDEAD0101;
  if (unzigzag32(0xFFFFFFFF) != -2147483648) return 0xDEAD0102;
  if (unzigzag64(zigzag64(-9000000000001)) != -9000000000001) return 0xDEAD0103;

  // 2. COBS empty, single-zero, and 254/255-byte run vectors
  const inPtr = changetype<usize>(gKatIn);
  const encPtr = changetype<usize>(gKatEnc);
  const decPtr = changetype<usize>(gKatDec);

  // [] -> [0x01]
  if (cobsEncode(inPtr, 0, encPtr, 320) != 1 || load<u8>(encPtr) != 1) return 0xDEAD0104;
  if (cobsDecode(encPtr, 1, decPtr, 300) != 0) return 0xDEAD0105;

  // [0x00] -> [0x01, 0x01]
  store<u8>(inPtr, 0);
  if (cobsEncode(inPtr, 1, encPtr, 320) != 2) return 0xDEAD0106;
  if (cobsDecode(encPtr, 2, decPtr, 300) != 1 || load<u8>(decPtr) != 0) return 0xDEAD0107;

  // 254 non-zero bytes -> 255 bytes ([0xFF, ...254 bytes])
  for (let i = 0; i < 255; i++) {
    store<u8>(inPtr + <usize>i, <u8>((i % 253) + 1));
  }
  const e254 = cobsEncode(inPtr, 254, encPtr, 320);
  if (e254 != 255 || load<u8>(encPtr) != 0xFF) return 0xDEAD0108;
  const d254 = cobsDecode(encPtr, e254, decPtr, 300);
  if (d254 != 254) return 0xDEAD0109;
  for (let i = 0; i < 254; i++) {
    if (load<u8>(decPtr + <usize>i) != load<u8>(inPtr + <usize>i)) return 0xDEAD010A;
  }

  // 255 non-zero bytes -> 257 bytes
  const e255 = cobsEncode(inPtr, 255, encPtr, 320);
  if (e255 != 257) return 0xDEAD010B;
  const d255 = cobsDecode(encPtr, e255, decPtr, 300);
  if (d255 != 255) return 0xDEAD010C;

  // Corrupt COBS frame (mid-frame 0x00) must be rejected
  store<u8>(encPtr + 5, 0);
  if (cobsDecode(encPtr, e255, decPtr, 300) >= 0) return 0xDEAD010D;

  // 3. Saturating float-to-int runtime verification (NaN -> 0, +Inf -> MAX, -Inf -> MIN)
  unchecked((gEdgeFloats[0] = NaN));
  unchecked((gEdgeFloats[1] = Infinity));
  unchecked((gEdgeFloats[2] = -Infinity));
  unchecked((gEdgeFloats[3] = 12.345));
  if (satQuantizeI32(unchecked(gEdgeFloats[0]), 1.0) != 0) return 0xDEAD010E;
  if (satQuantizeI32(unchecked(gEdgeFloats[1]), 1.0) != 2147483647) return 0xDEAD010F;
  if (satQuantizeI32(unchecked(gEdgeFloats[2]), 1.0) != -2147483648) return 0xDEAD0110;
  if (satQuantizeI32(unchecked(gEdgeFloats[3]), 100.0) != 1235) return 0xDEAD0111;

  return 0;
}

function framesEqual(a: RpcFrame, b: RpcFrame): bool {
  if (a.seq != b.seq || a.endpointHash != b.endpointHash || a.kind != b.kind) return false;
  if (a.kind == RPC_TELEMETRY) {
    if (a.timestampUs != b.timestampUs || a.nodeId != b.nodeId || a.sampleCount != b.sampleCount) {
      return false;
    }
    for (let k = 0; k < a.sampleCount; k++) {
      if (
        unchecked(a.sampleChan[k]) != unchecked(b.sampleChan[k]) ||
        unchecked(a.sampleMv[k]) != unchecked(b.sampleMv[k]) ||
        unchecked(a.sampleTempX100[k]) != unchecked(b.sampleTempX100[k]) ||
        unchecked(a.hasStatus[k]) != unchecked(b.hasStatus[k]) ||
        unchecked(a.sampleStatus[k]) != unchecked(b.sampleStatus[k])
      ) {
        return false;
      }
    }
    return true;
  }
  if (a.kind == RPC_COMMAND) {
    if (
      a.cmdOp != b.cmdOp ||
      a.targetMask != b.targetMask ||
      a.deadlineDeltaMs != b.deadlineDeltaMs ||
      a.blobLen != b.blobLen
    ) {
      return false;
    }
  } else {
    if (a.ackCode != b.ackCode || a.ackFlags != b.ackFlags || a.blobLen != b.blobLen) {
      return false;
    }
  }
  for (let i = 0; i < a.blobLen; i++) {
    if (unchecked(a.blob[i]) != unchecked(b.blob[i])) return false;
  }
  return true;
}

export function benchmark(): u64 {
  const katErr = runKAT();
  if (katErr != 0) return katErr;

  const wirePtr = changetype<usize>(gWireBuf);
  let wirePos: i32 = 0;
  let rng: u64 = 0x517CC1B727220A95;
  let h: u64 = 14695981039346656037;

  // Encode 128 Postcard+CRC16+COBS packets into contiguous 0x00-delimited wire stream
  for (let i = 0; i < PACKET_COUNT; i++) {
    rng = buildSyntheticRpcFrame(gTxFrame, i, rng);
    const pktLen = encodeRpcPacket(gTxFrame, wirePtr + <usize>wirePos, WIRE_CAP - wirePos);
    if (pktLen <= 0) return 0xDEAD0201;
    h = fnv1a64(h, <u64>pktLen);
    wirePos += pktLen;
  }

  // Scan 0x00-delimited COBS wire stream, decode every packet, and cross-verify against generator
  let scanPos: i32 = 0;
  let rngVerify: u64 = 0x517CC1B727220A95;
  let decodedCount: i32 = 0;

  while (scanPos < wirePos) {
    let endPos = scanPos;
    while (endPos < wirePos && load<u8>(wirePtr + <usize>endPos) != 0) {
      endPos++;
    }
    if (endPos >= wirePos) return 0xDEAD0301;
    const cobsLen = endPos - scanPos;

    if (!decodeRpcPacket(wirePtr + <usize>scanPos, cobsLen, gRxFrame)) {
      return 0xDEAD0302;
    }

    rngVerify = buildSyntheticRpcFrame(gTxFrame, decodedCount, rngVerify);
    if (!framesEqual(gTxFrame, gRxFrame)) return 0xDEAD0303;

    h = fnv1a64(h, <u64>gRxFrame.seq);
    h = fnv1a64(h, <u64>gRxFrame.endpointHash);
    if (gRxFrame.kind == RPC_TELEMETRY) {
      h = fnv1a64(h, gRxFrame.timestampUs ^ <u64>gRxFrame.nodeId);
      for (let k = 0; k < gRxFrame.sampleCount; k++) {
        h = fnv1a64(
          h,
          <u64>unchecked(gRxFrame.sampleMv[k]) ^ (<u64>unchecked(gRxFrame.sampleTempX100[k]) << 24)
        );
      }
    } else if (gRxFrame.kind == RPC_COMMAND) {
      h = fnv1a64(h, <u64>gRxFrame.targetMask ^ <u64>gRxFrame.deadlineDeltaMs);
    } else {
      h = fnv1a64(h, <u64>gRxFrame.ackCode ^ (<u64>gRxFrame.ackFlags << 16));
    }

    scanPos = endPos + 1;
    decodedCount++;
  }

  if (decodedCount != PACKET_COUNT) return 0xDEAD0304;
  h = fnv1a64(h, <u64>wirePos);
  return h;
}
