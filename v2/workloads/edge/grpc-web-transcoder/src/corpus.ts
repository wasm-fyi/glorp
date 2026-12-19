import { encodeBase64 } from "./base64_simd";
import { GRPC_FLAG_COMPRESSED, GRPC_FLAG_TRAILER } from "./framer";

export const rawMsgBuf: usize = memory.data(8192);
export const textStreamBuf: usize = memory.data(16384);

// Build synthetic deterministic gRPC-Web binary stream (multiple protobuf messages + 0x80 trailer)
// and encode it as chunked application/grpc-web-text Base64
export function buildSyntheticGrpcWebStream(seed: u32, msgCount: i32, compressedFirst: bool, statusCode: i32): i32 {
  let pos = 0;
  let rng = seed;

  for (let m = 0; m < msgCount; m++) {
    rng = rng * 1664525 + 1013904223;
    const msgLen = 24 + <i32>((rng >> 16) & 0x7F); // 24..151 bytes
    const flags: u8 = (compressedFirst && m == 0) ? GRPC_FLAG_COMPRESSED : 0x00;
    store<u8>(rawMsgBuf + <usize>(pos + 0), flags);
    store<u8>(rawMsgBuf + <usize>(pos + 1), <u8>((msgLen >> 24) & 0xFF));
    store<u8>(rawMsgBuf + <usize>(pos + 2), <u8>((msgLen >> 16) & 0xFF));
    store<u8>(rawMsgBuf + <usize>(pos + 3), <u8>((msgLen >> 8) & 0xFF));
    store<u8>(rawMsgBuf + <usize>(pos + 4), <u8>(msgLen & 0xFF));
    pos += 5;

    for (let k = 0; k < msgLen; k++) {
      rng = rng * 1664525 + 1013904223;
      store<u8>(rawMsgBuf + <usize>(pos++), <u8>(rng >> 24));
    }
  }

  // Append 0x80 trailer frame
  const trailerStr = statusCode == 0
    ? "grpc-status: 0\r\ngrpc-message: OK\r\nx-edge-pop: SJC-04\r\n"
    : "grpc-status: 14\r\ngrpc-message: upstream unavailable\r\nx-retry-after: 500ms\r\n";
  const tLen = trailerStr.length;
  store<u8>(rawMsgBuf + <usize>(pos + 0), GRPC_FLAG_TRAILER);
  store<u8>(rawMsgBuf + <usize>(pos + 1), <u8>((tLen >> 24) & 0xFF));
  store<u8>(rawMsgBuf + <usize>(pos + 2), <u8>((tLen >> 16) & 0xFF));
  store<u8>(rawMsgBuf + <usize>(pos + 3), <u8>((tLen >> 8) & 0xFF));
  store<u8>(rawMsgBuf + <usize>(pos + 4), <u8>(tLen & 0xFF));
  pos += 5;
  for (let k = 0; k < tLen; k++) {
    store<u8>(rawMsgBuf + <usize>(pos++), <u8>trailerStr.charCodeAt(k));
  }

  // Encode raw gRPC-Web binary into Base64 text stream
  return pos;
}

export function encodeToTextStream(rawLen: i32): i32 {
  return encodeBase64(rawMsgBuf, rawLen, textStreamBuf, 16384);
}
