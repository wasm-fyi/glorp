@inline
export function readU16BE(ptr: usize): u16 {
  const hi = <u16>load<u8>(ptr);
  const lo = <u16>load<u8>(ptr + 1);
  return (hi << 8) | lo;
}

@inline
export function writeU16BE(ptr: usize, val: u16): void {
  store<u8>(ptr, <u8>(val >> 8));
  store<u8>(ptr + 1, <u8>(val & 0xff));
}

export function accumulateBE16(acc: u32, ptr: usize, len: i32): u32 {
  let i: i32 = 0;
  const evenLen = len & ~1;
  while (i < evenLen) {
    const w = (<u32>load<u8>(ptr + <usize>i) << 8) | <u32>load<u8>(ptr + <usize>i + 1);
    acc += w;
    i += 2;
  }
  if ((len & 1) != 0) {
    acc += <u32>load<u8>(ptr + <usize>i) << 8;
  }
  return acc;
}

@inline
export function foldOnesComplement(acc: u32): u16 {
  acc = (acc & 0xffff) + (acc >> 16);
  acc = (acc & 0xffff) + (acc >> 16);
  return <u16>((~acc) & 0xffff);
}

export function ipv4PseudoSum(srcIpPtr: usize, dstIpPtr: usize, proto: u8, udpLen: u16): u32 {
  let acc: u32 = 0;
  acc = accumulateBE16(acc, srcIpPtr, 4);
  acc = accumulateBE16(acc, dstIpPtr, 4);
  acc += <u32>proto;
  acc += <u32>udpLen;
  return acc;
}

export function ipv6PseudoSum(srcIpPtr: usize, dstIpPtr: usize, nextHdr: u8, udpLen: u32): u32 {
  let acc: u32 = 0;
  acc = accumulateBE16(acc, srcIpPtr, 16);
  acc = accumulateBE16(acc, dstIpPtr, 16);
  acc += (udpLen >> 16) + (udpLen & 0xffff);
  acc += <u32>nextHdr;
  return acc;
}

export function computeUdpV4Checksum(ipHdrPtr: usize, udpPtr: usize, udpLen: i32): u16 {
  let acc = ipv4PseudoSum(ipHdrPtr + 12, ipHdrPtr + 16, 17, <u16>udpLen);
  // Sum UDP header + payload skipping checksum field at offset 6..8
  acc += <u32>readU16BE(udpPtr);
  acc += <u32>readU16BE(udpPtr + 2);
  acc += <u32>readU16BE(udpPtr + 4);
  if (udpLen > 8) {
    acc = accumulateBE16(acc, udpPtr + 8, udpLen - 8);
  }
  const c = foldOnesComplement(acc);
  // RFC 768: 0x0000 checksum is transmitted as 0xFFFF
  return c == 0 ? 0xffff : c;
}

export function verifyUdpV4Checksum(ipHdrPtr: usize, udpPtr: usize, udpLen: i32): bool {
  const pktSum = readU16BE(udpPtr + 6);
  if (pktSum == 0) return true; // RFC 768: optional in IPv4 when 0
  let acc = ipv4PseudoSum(ipHdrPtr + 12, ipHdrPtr + 16, 17, <u16>udpLen);
  acc = accumulateBE16(acc, udpPtr, udpLen);
  return foldOnesComplement(acc) == 0;
}

export function computeUdpV6Checksum(ip6HdrPtr: usize, udpPtr: usize, udpLen: i32): u16 {
  let acc = ipv6PseudoSum(ip6HdrPtr + 8, ip6HdrPtr + 24, 17, <u32>udpLen);
  acc += <u32>readU16BE(udpPtr);
  acc += <u32>readU16BE(udpPtr + 2);
  acc += <u32>readU16BE(udpPtr + 4);
  if (udpLen > 8) {
    acc = accumulateBE16(acc, udpPtr + 8, udpLen - 8);
  }
  const c = foldOnesComplement(acc);
  return c == 0 ? 0xffff : c;
}

export function verifyUdpV6Checksum(ip6HdrPtr: usize, udpPtr: usize, udpLen: i32): bool {
  const pktSum = readU16BE(udpPtr + 6);
  if (pktSum == 0) return false; // RFC 8200: 0 is invalid in IPv6 UDP
  let acc = ipv6PseudoSum(ip6HdrPtr + 8, ip6HdrPtr + 24, 17, <u32>udpLen);
  acc = accumulateBE16(acc, udpPtr, udpLen);
  return foldOnesComplement(acc) == 0;
}

// RFC 1624 Eq. 3: HC' = ~(~HC + ~m + m')
@inline
export function rfc1624Update16(oldCheck: u16, oldWord: u16, newWord: u16): u16 {
  let sum: u32 = (<u32>(~oldCheck & 0xffff)) + (<u32>(~oldWord & 0xffff)) + <u32>newWord;
  sum = (sum & 0xffff) + (sum >> 16);
  sum = (sum & 0xffff) + (sum >> 16);
  let res = <u16>((~sum) & 0xffff);
  return res == 0 ? 0xffff : res;
}

export function rfc1624Nat44Update(
  oldCheck: u16,
  oldIpPtr: usize,
  newIpPtr: usize,
  oldPort: u16,
  newPort: u16
): u16 {
  let hc = rfc1624Update16(oldCheck, readU16BE(oldIpPtr), readU16BE(newIpPtr));
  hc = rfc1624Update16(hc, readU16BE(oldIpPtr + 2), readU16BE(newIpPtr + 2));
  hc = rfc1624Update16(hc, oldPort, newPort);
  return hc;
}

export function rfc1624Nat66Update(
  oldCheck: u16,
  oldIp6Ptr: usize,
  newIp6Ptr: usize,
  oldPort: u16,
  newPort: u16
): u16 {
  let hc = oldCheck;
  for (let i: usize = 0; i < 16; i += 2) {
    hc = rfc1624Update16(hc, readU16BE(oldIp6Ptr + i), readU16BE(newIp6Ptr + i));
  }
  hc = rfc1624Update16(hc, oldPort, newPort);
  return hc;
}
