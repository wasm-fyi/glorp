// DJB Netstring encoder and decoder: "<len>:<payload>,"

import { copyBytes, writeAsciiUint, parseLengthPrefix } from "./mem";

const NS_LEN_TMP: usize = memory.data(4);

// Encodes payload[0..len) as "<len>:<payload>," at out[pos..]. Returns new pos, or -1 on overflow.
export function netstringEncode(payload: usize, len: i32, out: usize, pos: i32, cap: i32): i32 {
  if (len < 0) return -1;
  let p: i32 = writeAsciiUint(out, pos, cap, <u32>len);
  if (p < 0 || p + 1 + len + 1 > cap) return -1;
  store<u8>(out + <usize>p, 58); // ':'
  p++;
  copyBytes(out + <usize>p, payload, len);
  p += len;
  store<u8>(out + <usize>p, 44); // ','
  return p + 1;
}

// Decodes one DJB Netstring from wire[pos..end).
// Writes payload offset to outOff, payload length to outLen, and returns next wire pos (or -1 on error).
export function netstringDecode(wire: usize, pos: i32, end: i32, outOff: usize, outLen: usize): i32 {
  const payloadOff: i32 = parseLengthPrefix(wire, pos, end, NS_LEN_TMP);
  if (payloadOff < 0) return -1;
  // parseLengthPrefix returns len and stores payloadOff in NS_LEN_TMP
  const len: i32 = payloadOff;
  const dataStart: i32 = load<i32>(NS_LEN_TMP);
  if (len < 0 || dataStart + len >= end) return -1;
  if (load<u8>(wire + <usize>(dataStart + len)) != 44) return -1; // must end with ','
  store<i32>(outOff, dataStart);
  store<i32>(outLen, len);
  return dataStart + len + 1;
}
