import "./abort";
import { Base64StreamDecoder, encodeBase64 } from "./base64_simd";
import { buildSyntheticGrpcWebStream, encodeToTextStream, rawMsgBuf, textStreamBuf } from "./corpus";
import { GrpcWebToH2Transcoder, http2ToGrpcWebBinary } from "./framer";

const decChunkBuf: usize = memory.data(4096);
const h2OutBuf: usize = memory.data(16384);
const roundtripBinBuf: usize = memory.data(16384);
const roundtripTxtBuf: usize = memory.data(16384);

const b64Dec = new Base64StreamDecoder();
const transcoder = new GrpcWebToH2Transcoder();

function fnv1a64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  const chunkSizes: StaticArray<i32> = [7, 13, 29, 64, 19, 43, 128, 11];

  for (let s = 0; s < 16; s++) {
    const msgCount = 3 + (s & 3);
    const compressed = (s & 1) != 0;
    const status = (s % 5 == 0) ? 14 : 0;
    const rawLen = buildSyntheticGrpcWebStream(0x9E3779B9 + <u32>(s * 7919), msgCount, compressed, status);
    const txtLen = encodeToTextStream(rawLen);

    b64Dec.reset();
    transcoder.reset(<u32>(1 + s * 2));

    // Stream Base64 text across non-aligned chunk boundaries into SIMD decoder -> 5B ring -> HTTP/2 frames
    const cSize = unchecked(chunkSizes[s & 7]);
    let pos = 0;
    let h2Total = 0;
    while (pos < txtLen) {
      const n = (pos + cSize <= txtLen) ? cSize : (txtLen - pos);
      const binN = b64Dec.feed(textStreamBuf + <usize>pos, n, decChunkBuf, 4096);
      if (b64Dec.error) return 0xDEAD0001;
      transcoder.pushRing(decChunkBuf, binN);
      const h2N = transcoder.drainToHttp2(h2OutBuf + <usize>h2Total, 16384 - h2Total);
      h2Total += h2N;
      pos += n;
    }

    if (transcoder.error || transcoder.dataFrames != msgCount || transcoder.trailerFrames != 1 || transcoder.grpcStatus != status) {
      return 0xDEAD0002;
    }

    // Reverse transcode HTTP/2 frames back to gRPC-Web binary and verify exact byte match
    const rtBinLen = http2ToGrpcWebBinary(h2OutBuf, h2Total, roundtripBinBuf, 16384);
    if (rtBinLen != rawLen) return 0xDEAD0003;
    for (let i = 0; i < rawLen; i++) {
      if (load<u8>(roundtripBinBuf + <usize>i) != load<u8>(rawMsgBuf + <usize>i)) {
        return 0xDEAD0004;
      }
    }

    // Re-encode to Base64 and verify text stream identity
    const rtTxtLen = encodeBase64(roundtripBinBuf, rtBinLen, roundtripTxtBuf, 16384);
    if (rtTxtLen != txtLen) return 0xDEAD0005;

    h = fnv1a64(h, <u64><u32>h2Total);
    h = fnv1a64(h, <u64><u32>transcoder.trailerKVCount);
    h = fnv1a64(h, <u64><u32>transcoder.grpcStatus);
    for (let i = 0; i < h2Total; i++) {
      h = fnv1a64(h, <u64>load<u8>(h2OutBuf + <usize>i));
    }
  }

  return h;
}
