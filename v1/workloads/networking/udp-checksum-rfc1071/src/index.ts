import {
  computeUdpV4Checksum,
  computeUdpV6Checksum,
  readU16BE,
  rfc1624Nat44Update,
  rfc1624Nat66Update,
  verifyUdpV4Checksum,
  verifyUdpV6Checksum,
  writeU16BE,
} from "./checksum";

const PKT_BUF_PTR = memory.data(2048);
const OLD_ADDR_PTR = memory.data(16);
const NEW_ADDR_PTR = memory.data(16);

@inline
function fnv1a64u64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

@inline
function splitmix64(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

function fillBytes(ptr: usize, len: i32, seed: u64): u64 {
  let s = seed;
  for (let i: i32 = 0; i < len; i++) {
    if ((i & 7) == 0) s = splitmix64(s);
    store<u8>(ptr + <usize>i, <u8>((s >> ((i & 7) * 8)) & 0xff));
  }
  return s;
}

export function benchmark(): u64 {
  let digest: u64 = 14695981039346656037;
  let rng: u64 = 0x5544_5043_484b_1071;

  let v4Verified: u32 = 0;
  let v6Verified: u32 = 0;
  let natMatches: u32 = 0;
  let corruptDetected: u32 = 0;

  // 64 IPv4 + UDP packets with varied odd/even payload lengths and RFC 1624 NAT44 rewrites
  for (let idx: i32 = 0; idx < 64; idx++) {
    const payloadLen = 17 + ((idx * 37) % 1400);
    const udpLen = 8 + payloadLen;
    const ipHdr = PKT_BUF_PTR;
    const udpHdr = PKT_BUF_PTR + 20;

    // Build IPv4 20-byte header
    store<u8>(ipHdr + 0, 0x45);
    store<u8>(ipHdr + 1, 0x00);
    writeU16BE(ipHdr + 2, <u16>(20 + udpLen));
    writeU16BE(ipHdr + 4, <u16>(0x1000 + idx));
    writeU16BE(ipHdr + 6, 0x4000);
    store<u8>(ipHdr + 8, 64);
    store<u8>(ipHdr + 9, 17); // UDP
    writeU16BE(ipHdr + 10, 0);
    // src IP 10.x.y.z, dst IP 198.51.100.w
    store<u8>(ipHdr + 12, 10);
    store<u8>(ipHdr + 13, <u8>(idx & 0xff));
    store<u8>(ipHdr + 14, <u8>((idx * 7) & 0xff));
    store<u8>(ipHdr + 15, <u8>(10 + idx));
    store<u8>(ipHdr + 16, 198);
    store<u8>(ipHdr + 17, 51);
    store<u8>(ipHdr + 18, 100);
    store<u8>(ipHdr + 19, <u8>(20 + (idx & 63)));

    const srcPort: u16 = <u16>(40000 + idx * 13);
    const dstPort: u16 = <u16>(5353 + (idx & 7));
    writeU16BE(udpHdr + 0, srcPort);
    writeU16BE(udpHdr + 2, dstPort);
    writeU16BE(udpHdr + 4, <u16>udpLen);
    writeU16BE(udpHdr + 6, 0);

    rng = fillBytes(udpHdr + 8, payloadLen, rng);

    const csum = computeUdpV4Checksum(ipHdr, udpHdr, udpLen);
    writeU16BE(udpHdr + 6, csum);

    if (verifyUdpV4Checksum(ipHdr, udpHdr, udpLen)) {
      v4Verified++;
    }

    // Save old src IP (4 bytes), apply NAT44 SNAT (203.0.113.x : newPort)
    for (let k: usize = 0; k < 4; k++) {
      store<u8>(OLD_ADDR_PTR + k, load<u8>(ipHdr + 12 + k));
    }
    store<u8>(NEW_ADDR_PTR + 0, 203);
    store<u8>(NEW_ADDR_PTR + 1, 0);
    store<u8>(NEW_ADDR_PTR + 2, 113);
    store<u8>(NEW_ADDR_PTR + 3, <u8>(100 + idx));
    const newSrcPort: u16 = <u16>(61000 + idx * 17);

    const incSum = rfc1624Nat44Update(csum, OLD_ADDR_PTR, NEW_ADDR_PTR, srcPort, newSrcPort);

    for (let k: usize = 0; k < 4; k++) {
      store<u8>(ipHdr + 12 + k, load<u8>(NEW_ADDR_PTR + k));
    }
    writeU16BE(udpHdr + 0, newSrcPort);

    const fullRecalc = computeUdpV4Checksum(ipHdr, udpHdr, udpLen);
    if (incSum == fullRecalc) {
      natMatches++;
    }
    writeU16BE(udpHdr + 6, incSum);
    if (!verifyUdpV4Checksum(ipHdr, udpHdr, udpLen)) {
      digest = fnv1a64u64(digest, 0xdead);
    }

    // Corrupt last payload byte and verify detection
    const lastPtr = udpHdr + <usize>(udpLen - 1);
    store<u8>(lastPtr, load<u8>(lastPtr) ^ 0x01);
    if (!verifyUdpV4Checksum(ipHdr, udpHdr, udpLen)) {
      corruptDetected++;
    }

    digest = fnv1a64u64(digest, (<u64>csum << 16) | <u64>incSum);
  }

  // 64 IPv6 + UDP packets with RFC 1624 NAT66 rewrites
  for (let idx: i32 = 0; idx < 64; idx++) {
    const payloadLen = 24 + ((idx * 41) % 1350);
    const udpLen = 8 + payloadLen;
    const ip6Hdr = PKT_BUF_PTR;
    const udpHdr = PKT_BUF_PTR + 40;

    // IPv6 40-byte header
    store<u8>(ip6Hdr + 0, 0x60);
    store<u8>(ip6Hdr + 1, 0x00);
    store<u8>(ip6Hdr + 2, 0x00);
    store<u8>(ip6Hdr + 3, 0x00);
    writeU16BE(ip6Hdr + 4, <u16>udpLen);
    store<u8>(ip6Hdr + 6, 17); // Next Header = UDP
    store<u8>(ip6Hdr + 7, 64);

    // 2001:db8:1::idx -> 2001:db8:2::idx
    for (let k: usize = 0; k < 16; k++) {
      store<u8>(ip6Hdr + 8 + k, 0);
      store<u8>(ip6Hdr + 24 + k, 0);
    }
    writeU16BE(ip6Hdr + 8, 0x2001);
    writeU16BE(ip6Hdr + 10, 0x0db8);
    writeU16BE(ip6Hdr + 12, 0x0001);
    writeU16BE(ip6Hdr + 22, <u16>(0x100 + idx));

    writeU16BE(ip6Hdr + 24, 0x2001);
    writeU16BE(ip6Hdr + 26, 0x0db8);
    writeU16BE(ip6Hdr + 28, 0x0002);
    writeU16BE(ip6Hdr + 38, <u16>(0x200 + idx));

    const srcPort: u16 = <u16>(32000 + idx * 19);
    const dstPort: u16 = <u16>(8443 + (idx & 15));
    writeU16BE(udpHdr + 0, srcPort);
    writeU16BE(udpHdr + 2, dstPort);
    writeU16BE(udpHdr + 4, <u16>udpLen);
    writeU16BE(udpHdr + 6, 0);

    rng = fillBytes(udpHdr + 8, payloadLen, rng);

    const csum = computeUdpV6Checksum(ip6Hdr, udpHdr, udpLen);
    writeU16BE(udpHdr + 6, csum);

    if (verifyUdpV6Checksum(ip6Hdr, udpHdr, udpLen)) {
      v6Verified++;
    }

    // NAT66 rewrite src IPv6 prefix + src port
    for (let k: usize = 0; k < 16; k++) {
      const b = load<u8>(ip6Hdr + 8 + k);
      store<u8>(OLD_ADDR_PTR + k, b);
      store<u8>(NEW_ADDR_PTR + k, b);
    }
    writeU16BE(NEW_ADDR_PTR + 4, 0x00ff);
    writeU16BE(NEW_ADDR_PTR + 14, <u16>(0x9000 + idx));
    const newSrcPort: u16 = <u16>(55000 + idx * 23);

    const incSum = rfc1624Nat66Update(csum, OLD_ADDR_PTR, NEW_ADDR_PTR, srcPort, newSrcPort);

    for (let k: usize = 0; k < 16; k++) {
      store<u8>(ip6Hdr + 8 + k, load<u8>(NEW_ADDR_PTR + k));
    }
    writeU16BE(udpHdr + 0, newSrcPort);

    const fullRecalc = computeUdpV6Checksum(ip6Hdr, udpHdr, udpLen);
    if (incSum == fullRecalc) {
      natMatches++;
    }
    writeU16BE(udpHdr + 6, incSum);

    // Corrupt byte and check detection
    const midPtr = udpHdr + <usize>(8 + (payloadLen >> 1));
    store<u8>(midPtr, load<u8>(midPtr) ^ 0x80);
    if (!verifyUdpV6Checksum(ip6Hdr, udpHdr, udpLen)) {
      corruptDetected++;
    }

    digest = fnv1a64u64(digest, (<u64>csum << 16) | <u64>incSum);
  }

  digest = fnv1a64u64(digest, (<u64>v4Verified << 24) | (<u64>v6Verified << 16) | (<u64>natMatches << 8) | <u64>corruptDetected);
  return digest;
}
