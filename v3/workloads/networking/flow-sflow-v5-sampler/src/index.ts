import "./abort";
import {
  DGRAM_PTR,
  IF_CAP,
  IF_STRIDE,
  IF_TABLE_PTR,
  TOPK_CAP,
  TOPK_PTR,
  arenaReset,
} from "./arena";
import {
  CollectorStats,
  parseSflowV5Datagram,
  writeU16BE,
  writeU32BE,
  writeU64BE,
} from "./sflow_v5";

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

function synthRawEthernetFrame(dst: usize, seed: u32, isV6: bool, withVlan: bool): usize {
  let pos: usize = 0;
  // Dst MAC + Src MAC
  for (let i: usize = 0; i < 12; i++) {
    store<u8>(dst + pos, <u8>((seed + <u32>i * 17) & 0xff));
    pos++;
  }
  if (withVlan) {
    writeU16BE(dst + pos, 0x8100);
    writeU16BE(dst + pos + 2, 100 + (seed & 31));
    pos += 4;
  }
  if (!isV6) {
    writeU16BE(dst + pos, 0x0800);
    pos += 2;
    // IPv4 20B header
    store<u8>(dst + pos, 0x45);
    store<u8>(dst + pos + 1, 0x00);
    writeU16BE(dst + pos + 2, 128);
    writeU16BE(dst + pos + 4, seed & 0xffff);
    writeU16BE(dst + pos + 6, 0x4000);
    store<u8>(dst + pos + 8, 64);
    store<u8>(dst + pos + 9, (seed & 1) == 0 ? 6 : 17); // TCP or UDP
    writeU16BE(dst + pos + 10, 0);
    // Hot-hitter skewed source/dest IPv4 distribution
    const flowId = seed & 15;
    writeU32BE(dst + pos + 12, 0x0a010000 | (flowId << 8) | ((seed >> 4) & 3));
    writeU32BE(dst + pos + 16, 0xc0a80100 | (flowId & 7));
    pos += 20;
    // L4 ports (src, dst)
    writeU16BE(dst + pos, 40000 + (flowId * 13));
    writeU16BE(dst + pos + 2, (seed & 1) == 0 ? 443 : 53);
    pos += 8;
  } else {
    writeU16BE(dst + pos, 0x86dd);
    pos += 2;
    // IPv6 40B header
    writeU32BE(dst + pos, 0x60000000 | (seed & 0xffff));
    writeU16BE(dst + pos + 4, 96);
    store<u8>(dst + pos + 6, 6); // TCP
    store<u8>(dst + pos + 7, 64);
    const flowId = seed & 7;
    writeU32BE(dst + pos + 8, 0x20010db8);
    writeU32BE(dst + pos + 12, flowId);
    writeU32BE(dst + pos + 16, 0);
    writeU32BE(dst + pos + 20, 1 + (seed & 3));
    writeU32BE(dst + pos + 24, 0x20010db8);
    writeU32BE(dst + pos + 28, 0x8000 | flowId);
    writeU32BE(dst + pos + 32, 0);
    writeU32BE(dst + pos + 36, 0x100 + flowId);
    pos += 40;
    writeU16BE(dst + pos, 50000 + flowId);
    writeU16BE(dst + pos + 2, 443);
    pos += 8;
  }
  // Pad to 4-byte boundary
  while ((pos & 3) != 0) {
    store<u8>(dst + pos, 0);
    pos++;
  }
  return pos;
}

function buildSflowDatagram(dgramIdx: u32): usize {
  let p = DGRAM_PTR;
  // sFlow v5 header
  writeU32BE(p + 0, 5);            // version = 5
  writeU32BE(p + 4, 1);            // agent IPv4
  writeU32BE(p + 8, 0x0a000001);   // 10.0.0.1
  writeU32BE(p + 12, dgramIdx & 3);
  writeU32BE(p + 16, dgramIdx + 1);
  writeU32BE(p + 20, 86400000 + dgramIdx * 100);
  const numSamples: u32 = 10;
  writeU32BE(p + 24, numSamples);
  p += 28;

  for (let s: u32 = 0; s < numSamples; s++) {
    const seed = dgramIdx * 31 + s * 7;
    if (s < 8) {
      // Flow Sample (format = 1)
      const sampleHdrPtr = p;
      writeU32BE(p, 1);
      p += 8; // skip length, fill later
      const bodyStart = p;

      writeU32BE(p + 0, dgramIdx * 10 + s);
      writeU32BE(p + 4, 1 + (s & 7)); // source_id
      const rate: u32 = (s & 3) == 0 ? 1024 : ((s & 1) == 0 ? 256 : 64);
      writeU32BE(p + 8, rate);
      writeU32BE(p + 12, (dgramIdx * 8 + s) * rate);
      writeU32BE(p + 16, s & 1);
      writeU32BE(p + 20, 1 + (s & 7));
      writeU32BE(p + 24, 2 + ((s + 1) & 7));
      writeU32BE(p + 28, 3); // 3 flow records: Raw Packet + ExtSwitch + ExtRouter
      p += 32;

      // Record 1: Raw Packet Header (format=1)
      const rec1Hdr = p;
      writeU32BE(p, 1);
      p += 8;
      const r1Start = p;
      const pktBytes = synthRawEthernetFrame(p + 16, seed, (s % 3) == 0, (s & 1) == 0);
      writeU32BE(p + 0, 1); // Ethernet
      writeU32BE(p + 4, 128 + ((seed * 29) & 1023));
      writeU32BE(p + 8, 4); // stripped FCS
      writeU32BE(p + 12, <u32>pktBytes);
      p += 16 + pktBytes;
      writeU32BE(rec1Hdr + 4, <u32>(p - r1Start));

      // Record 2: Extended Switch Data (format=1001)
      writeU32BE(p + 0, 1001);
      writeU32BE(p + 4, 16);
      writeU32BE(p + 8, 100 + (seed & 31));
      writeU32BE(p + 12, 3);
      writeU32BE(p + 16, 200 + (seed & 15));
      writeU32BE(p + 20, 5);
      p += 24;

      // Record 3: Extended Router Data (format=1002)
      writeU32BE(p + 0, 1002);
      writeU32BE(p + 4, 16);
      writeU32BE(p + 8, 1);
      writeU32BE(p + 12, 0xc0a80001);
      writeU32BE(p + 16, 24);
      writeU32BE(p + 20, 20);
      p += 24;

      writeU32BE(sampleHdrPtr + 4, <u32>(p - bodyStart));
    } else {
      // Counter Sample (format = 2)
      const sampleHdrPtr = p;
      writeU32BE(p, 2);
      p += 8;
      const bodyStart = p;

      writeU32BE(p + 0, dgramIdx * 2 + (s - 8));
      writeU32BE(p + 4, 1 + ((dgramIdx + s) & 31));
      writeU32BE(p + 8, 2); // Generic + Ethernet counters
      p += 12;

      // Generic Interface Counters (format=1, 88 bytes)
      writeU32BE(p + 0, 1);
      writeU32BE(p + 4, 88);
      const gc = p + 8;
      const ifIdx = 1 + ((dgramIdx + s) & 31);
      writeU32BE(gc + 0, ifIdx);
      writeU32BE(gc + 4, 6); // ethernetCsmacd
      writeU64BE(gc + 8, 10000000000); // 10 Gbps
      writeU32BE(gc + 16, 1);
      writeU32BE(gc + 20, 3);
      writeU64BE(gc + 24, <u64>(dgramIdx + 1) * 1048576 + <u64>s * 4096);
      writeU32BE(gc + 48, seed & 7);
      writeU64BE(gc + 56, <u64>(dgramIdx + 1) * 524288 + <u64>s * 2048);
      writeU32BE(gc + 80, (seed >> 2) & 3);
      p += 8 + 88;

      // Ethernet Interface Counters (format=2, 52 bytes)
      writeU32BE(p + 0, 2);
      writeU32BE(p + 4, 52);
      const ec = p + 8;
      writeU32BE(ec + 4, seed & 3);        // FCS errors
      writeU32BE(ec + 16, (seed >> 1) & 1); // late collisions
      p += 8 + 52;

      writeU32BE(sampleHdrPtr + 4, <u32>(p - bodyStart));
    }
  }
  return p - DGRAM_PTR;
}

export function benchmark(): u64 {
  arenaReset();

  const stats = new CollectorStats();
  let checksum: u64 = 0xcbf29ce484222325;

  for (let d: u32 = 0; d < 120; d++) {
    const len = buildSflowDatagram(d);
    const dg = parseSflowV5Datagram(DGRAM_PTR, len, stats);
    checksum = mix64(checksum, dg);
  }

  // Fold heavy-hitter top-K sketch entries and interface counters
  for (let i: i32 = 0; i < TOPK_CAP; i++) {
    const p = TOPK_PTR + (<usize>i << 5);
    const sig = load<u64>(p);
    if (sig != 0) {
      checksum = mix64(checksum, sig ^ load<u64>(p + 8) ^ load<u64>(p + 16));
    }
  }
  for (let i: i32 = 0; i < IF_CAP; i++) {
    const ip = IF_TABLE_PTR + <usize>i * IF_STRIDE;
    checksum = mix64(checksum, load<u64>(ip + 16) ^ load<u64>(ip + 24));
    checksum = mix64(checksum, <u64>load<u32>(ip + 40));
  }

  checksum = mix64(checksum, stats.scaledPackets);
  checksum = mix64(checksum, stats.scaledBytes);
  checksum = mix64(checksum, stats.ipv4Packets ^ (stats.ipv6Packets << 16));
  checksum = mix64(checksum, stats.extSwitchRecs ^ (stats.extRouterRecs << 16));
  checksum = mix64(checksum, stats.parseErrors);

  return checksum;
}
