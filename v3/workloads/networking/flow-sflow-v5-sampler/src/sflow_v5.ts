import {
  CMS_COLS,
  CMS_PTR,
  CMS_ROWS,
  IF_CAP,
  IF_STRIDE,
  IF_TABLE_PTR,
  TOPK_CAP,
  TOPK_PTR,
  TUPLE_KEY_PTR,
} from "./arena";
import { simdComputeSketchHashes } from "./simd_hash";

const ROW_HASHES_PTR: usize = memory.data(16);

@inline
export function readU16BE(ptr: usize): u32 {
  return (<u32>load<u8>(ptr) << 8) | <u32>load<u8>(ptr + 1);
}

@inline
export function readU32BE(ptr: usize): u32 {
  return (
    (<u32>load<u8>(ptr) << 24) |
    (<u32>load<u8>(ptr + 1) << 16) |
    (<u32>load<u8>(ptr + 2) << 8) |
    <u32>load<u8>(ptr + 3)
  );
}

@inline
export function readU64BE(ptr: usize): u64 {
  const hi = <u64>readU32BE(ptr);
  const lo = <u64>readU32BE(ptr + 4);
  return (hi << 32) | lo;
}

@inline
export function writeU32BE(ptr: usize, v: u32): void {
  store<u8>(ptr, <u8>((v >> 24) & 0xff));
  store<u8>(ptr + 1, <u8>((v >> 16) & 0xff));
  store<u8>(ptr + 2, <u8>((v >> 8) & 0xff));
  store<u8>(ptr + 3, <u8>(v & 0xff));
}

@inline
export function writeU16BE(ptr: usize, v: u32): void {
  store<u8>(ptr, <u8>((v >> 8) & 0xff));
  store<u8>(ptr + 1, <u8>(v & 0xff));
}

@inline
export function writeU64BE(ptr: usize, v: u64): void {
  writeU32BE(ptr, <u32>(v >> 32));
  writeU32BE(ptr + 4, <u32>(v & 0xffffffff));
}

export class CollectorStats {
  datagrams: u64 = 0;
  flowSamples: u64 = 0;
  counterSamples: u64 = 0;
  scaledPackets: u64 = 0;
  scaledBytes: u64 = 0;
  ipv4Packets: u64 = 0;
  ipv6Packets: u64 = 0;
  vlanTagged: u64 = 0;
  extSwitchRecs: u64 = 0;
  extRouterRecs: u64 = 0;
  parseErrors: u64 = 0;
}

function updateSketchAndTopK(
  scaledBytes: u64,
  samplingRate: u64,
  vlanTag: u32,
  protoPorts: u32
): void {
  const flowSig = simdComputeSketchHashes(TUPLE_KEY_PTR, ROW_HASHES_PTR);

  let minEst: u64 = 0xffffffffffffffff;
  for (let r: usize = 0; r < CMS_ROWS; r++) {
    const col = <usize>load<u32>(ROW_HASHES_PTR + (r << 2));
    const slotPtr = CMS_PTR + ((r * CMS_COLS + col) << 3);
    const cur = load<u64>(slotPtr) + scaledBytes;
    store<u64>(slotPtr, cur);
    if (cur < minEst) minEst = cur;
  }

  // Space-Saving top-K tracking
  let minIdx: i32 = 0;
  let minSlotBytes: u64 = 0xffffffffffffffff;
  for (let i: i32 = 0; i < TOPK_CAP; i++) {
    const p = TOPK_PTR + (<usize>i << 5);
    const sig = load<u64>(p);
    if (sig == flowSig) {
      store<u64>(p + 8, load<u64>(p + 8) + scaledBytes);
      store<u64>(p + 16, load<u64>(p + 16) + samplingRate);
      return;
    }
    if (sig == 0) {
      store<u64>(p, flowSig);
      store<u64>(p + 8, scaledBytes);
      store<u64>(p + 16, samplingRate);
      store<u32>(p + 24, vlanTag);
      store<u32>(p + 28, protoPorts);
      return;
    }
    const b = load<u64>(p + 8);
    if (b < minSlotBytes) {
      minSlotBytes = b;
      minIdx = i;
    }
  }
  if (minEst > minSlotBytes) {
    const p = TOPK_PTR + (<usize>minIdx << 5);
    store<u64>(p, flowSig);
    store<u64>(p + 8, minEst);
    store<u64>(p + 16, samplingRate);
    store<u32>(p + 24, vlanTag);
    store<u32>(p + 28, protoPorts);
  }
}

function decodeRawEthernetPacket(
  pktPtr: usize,
  hdrLen: usize,
  frameLen: u64,
  samplingRate: u64,
  stats: CollectorStats
): void {
  if (hdrLen < 14) return;
  let off: usize = 12;
  let ethType = readU16BE(pktPtr + off);
  off += 2;

  let vlanTag: u32 = 0;
  if (ethType == 0x8100 || ethType == 0x88a8) {
    if (off + 4 > hdrLen) return;
    vlanTag = readU16BE(pktPtr + off) & 0x0fff;
    ethType = readU16BE(pktPtr + off + 2);
    off += 4;
    stats.vlanTagged++;
  }

  memory.fill(TUPLE_KEY_PTR, 0, 32);

  if (ethType == 0x0800) {
    // IPv4
    if (off + 20 > hdrLen) return;
    const ihl = (<usize>(load<u8>(pktPtr + off) & 0x0f)) << 2;
    if (ihl < 20 || off + ihl > hdrLen) return;
    const proto = load<u8>(pktPtr + off + 9);
    // Copy src IP (4B) and dst IP (4B) into normalized 32B tuple key
    memory.copy(TUPLE_KEY_PTR, pktPtr + off + 12, 8);
    store<u8>(TUPLE_KEY_PTR + 8, proto);

    let ports: u32 = 0;
    const l4Off = off + ihl;
    if ((proto == 6 || proto == 17) && l4Off + 4 <= hdrLen) {
      ports = readU32BE(pktPtr + l4Off);
      store<u32>(TUPLE_KEY_PTR + 12, ports);
    }
    stats.ipv4Packets += samplingRate;
    updateSketchAndTopK(
      frameLen * samplingRate,
      samplingRate,
      vlanTag,
      (<u32>proto << 24) ^ ports
    );
  } else if (ethType == 0x86dd) {
    // IPv6
    if (off + 40 > hdrLen) return;
    const nextHdr = load<u8>(pktPtr + off + 6);
    // Copy src IPv6 (16B) + prefix of dst IPv6 (12B) + proto/ports
    memory.copy(TUPLE_KEY_PTR, pktPtr + off + 8, 28);
    store<u8>(TUPLE_KEY_PTR + 28, nextHdr);

    let ports: u32 = 0;
    const l4Off = off + 40;
    if ((nextHdr == 6 || nextHdr == 17) && l4Off + 4 <= hdrLen) {
      ports = readU32BE(pktPtr + l4Off);
      store<u16>(TUPLE_KEY_PTR + 30, <u16>(ports & 0xffff));
    }
    stats.ipv6Packets += samplingRate;
    updateSketchAndTopK(
      frameLen * samplingRate,
      samplingRate,
      vlanTag,
      (<u32>nextHdr << 24) ^ ports
    );
  }
}

export function parseSflowV5Datagram(
  bufPtr: usize,
  bufLen: usize,
  stats: CollectorStats
): u64 {
  if (bufLen < 28) {
    stats.parseErrors++;
    return 0;
  }
  const version = readU32BE(bufPtr);
  if (version != 5) {
    stats.parseErrors++;
    return 0;
  }

  const addrType = readU32BE(bufPtr + 4);
  let pos: usize = 8 + (addrType == 2 ? 16 : 4);
  if (pos + 16 > bufLen) {
    stats.parseErrors++;
    return 0;
  }
  const subAgentId = readU32BE(bufPtr + pos);
  const seqNum = readU32BE(bufPtr + pos + 4);
  const uptime = readU32BE(bufPtr + pos + 8);
  const numSamples = readU32BE(bufPtr + pos + 12);
  pos += 16;
  stats.datagrams++;

  let digest: u64 =
    (<u64>subAgentId << 32) ^ (<u64>seqNum * 0x9e3779b97f4a7c15) ^ <u64>uptime;

  for (let s: u32 = 0; s < numSamples; s++) {
    if (pos + 8 > bufLen) {
      stats.parseErrors++;
      break;
    }
    const sampleType = readU32BE(bufPtr + pos);
    const sampleLen = <usize>readU32BE(bufPtr + pos + 4);
    pos += 8;
    if (pos + sampleLen > bufLen) {
      stats.parseErrors++;
      break;
    }
    const sampleEnd = pos + sampleLen;
    const format = sampleType & 0xfff;
    const enterprise = sampleType >> 12;

    if (enterprise == 0 && (format == 1 || format == 3)) {
      // Flow Sample (1) or Expanded Flow Sample (3)
      const hdrMin: usize = format == 3 ? 44 : 32;
      if (pos + hdrMin > sampleEnd) {
        stats.parseErrors++;
        pos = sampleEnd;
        continue;
      }
      const fSeq = readU32BE(bufPtr + pos);
      let fPos = pos + (format == 3 ? 12 : 8);
      const samplingRate = <u64>readU32BE(bufPtr + fPos);
      const samplePool = readU32BE(bufPtr + fPos + 4);
      const drops = readU32BE(bufPtr + fPos + 8);
      fPos += format == 3 ? 28 : 16;
      const numRecs = readU32BE(bufPtr + fPos);
      fPos += 4;

      stats.flowSamples++;
      const effRate: u64 = samplingRate > 0 ? samplingRate : 1;
      stats.scaledPackets += effRate;
      digest ^= (<u64>fSeq << 16) ^ <u64>samplePool ^ <u64>drops;

      for (let r: u32 = 0; r < numRecs; r++) {
        if (fPos + 8 > sampleEnd) break;
        const recType = readU32BE(bufPtr + fPos);
        const recLen = <usize>readU32BE(bufPtr + fPos + 4);
        fPos += 8;
        if (fPos + recLen > sampleEnd) break;

        if (recType == 1 && recLen >= 16) {
          // Raw Packet Header
          const hdrProto = readU32BE(bufPtr + fPos);
          const frameLen = <u64>readU32BE(bufPtr + fPos + 4);
          const hdrSize = <usize>readU32BE(bufPtr + fPos + 12);
          stats.scaledBytes += frameLen * effRate;
          if (hdrProto == 1 && fPos + 16 + hdrSize <= fPos + recLen) {
            decodeRawEthernetPacket(
              bufPtr + fPos + 16,
              hdrSize,
              frameLen,
              effRate,
              stats
            );
          }
        } else if (recType == 1001 && recLen >= 16) {
          // Extended Switch Data
          const srcVlan = readU32BE(bufPtr + fPos);
          const dstVlan = readU32BE(bufPtr + fPos + 8);
          digest ^= (<u64>srcVlan << 12) ^ <u64>dstVlan;
          stats.extSwitchRecs++;
        } else if (recType == 1002 && recLen >= 16) {
          // Extended Router Data
          const nhType = readU32BE(bufPtr + fPos);
          const maskOff = fPos + 4 + (nhType == 2 ? 16 : 4);
          if (maskOff + 8 <= fPos + recLen) {
            const srcMask = readU32BE(bufPtr + maskOff);
            const dstMask = readU32BE(bufPtr + maskOff + 4);
            digest ^= (<u64>srcMask << 8) ^ <u64>dstMask;
          }
          stats.extRouterRecs++;
        }

        // XDR 4-byte alignment
        fPos += (recLen + 3) & ~3;
      }
    } else if (enterprise == 0 && (format == 2 || format == 4)) {
      // Counter Sample (2) or Expanded Counter Sample (4)
      const hdrMin: usize = format == 4 ? 16 : 12;
      if (pos + hdrMin > sampleEnd) {
        stats.parseErrors++;
        pos = sampleEnd;
        continue;
      }
      let cPos = pos + (format == 4 ? 12 : 8);
      const numRecs = readU32BE(bufPtr + cPos);
      cPos += 4;
      stats.counterSamples++;

      for (let r: u32 = 0; r < numRecs; r++) {
        if (cPos + 8 > sampleEnd) break;
        const recType = readU32BE(bufPtr + cPos);
        const recLen = <usize>readU32BE(bufPtr + cPos + 4);
        cPos += 8;
        if (cPos + recLen > sampleEnd) break;

        if (recType == 1 && recLen >= 88) {
          // Generic Interface Counters
          const ifIndex = readU32BE(bufPtr + cPos);
          const ifSpeed = readU64BE(bufPtr + cPos + 8);
          const ifInOctets = readU64BE(bufPtr + cPos + 24);
          const ifInErrors = readU32BE(bufPtr + cPos + 48);
          const ifOutOctets = readU64BE(bufPtr + cPos + 56);
          const ifOutErrors = readU32BE(bufPtr + cPos + 80);

          const slot = <usize>(ifIndex & (<u32>IF_CAP - 1));
          const ip = IF_TABLE_PTR + slot * IF_STRIDE;
          store<u32>(ip + 0, ifIndex);
          store<u64>(ip + 8, ifSpeed);
          store<u64>(ip + 16, ifInOctets);
          store<u64>(ip + 24, ifOutOctets);
          store<u32>(ip + 32, ifInErrors);
          store<u32>(ip + 36, ifOutErrors);
        } else if (recType == 2 && recLen >= 52) {
          // Ethernet Interface Counters
          const fcsErrors = readU32BE(bufPtr + cPos + 4);
          const lateCollisions = readU32BE(bufPtr + cPos + 16);
          const slot = <usize>(s & (<u32>IF_CAP - 1));
          const ip = IF_TABLE_PTR + slot * IF_STRIDE;
          store<u32>(ip + 40, load<u32>(ip + 40) + fcsErrors);
          store<u32>(ip + 44, load<u32>(ip + 44) + lateCollisions);
        }
        cPos += (recLen + 3) & ~3;
      }
    }
    pos = sampleEnd;
  }

  return digest;
}
