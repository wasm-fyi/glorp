import "./abort";
import { MAX_CHANNELS, RtspDemuxer } from "./demux";

const WIRE_CAP: i32 = 32768;
const WIRE_BUF: usize = memory.data(WIRE_CAP);

const gDemux = new RtspDemuxer();

function appendAscii(pos: i32, s: string): i32 {
  const n = s.length;
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(WIRE_BUF + <usize>(pos + i), <u8>s.charCodeAt(i));
  }
  return pos + n;
}

@inline
function writeBE16(pos: i32, v: u16): void {
  store<u8>(WIRE_BUF + <usize>pos, <u8>(v >> 8));
  store<u8>(WIRE_BUF + <usize>(pos + 1), <u8>(v & 0xFF));
}

@inline
function writeBE32(pos: i32, v: u32): void {
  store<u8>(WIRE_BUF + <usize>pos, <u8>((v >> 24) & 0xFF));
  store<u8>(WIRE_BUF + <usize>(pos + 1), <u8>((v >> 16) & 0xFF));
  store<u8>(WIRE_BUF + <usize>(pos + 2), <u8>((v >> 8) & 0xFF));
  store<u8>(WIRE_BUF + <usize>(pos + 3), <u8>(v & 0xFF));
}

function appendInterleavedRtp(
  posIn: i32,
  ch: u8,
  pt: u8,
  marker: bool,
  hasExt: bool,
  seq: u16,
  ts: u32,
  ssrc: u32,
  payloadBytes: i32
): i32 {
  let pos = posIn;
  const extLen = hasExt ? 8 : 0;
  const rtpLen = 12 + extLen + payloadBytes;
  store<u8>(WIRE_BUF + <usize>pos, 0x24); // '$'
  store<u8>(WIRE_BUF + <usize>(pos + 1), ch);
  writeBE16(pos + 2, <u16>rtpLen);
  pos += 4;

  store<u8>(WIRE_BUF + <usize>pos, <u8>(0x80 | (hasExt ? 0x10 : 0)));
  store<u8>(WIRE_BUF + <usize>(pos + 1), <u8>((marker ? 0x80 : 0) | (pt & 0x7F)));
  writeBE16(pos + 2, seq);
  writeBE32(pos + 4, ts);
  writeBE32(pos + 8, ssrc);
  pos += 12;

  if (hasExt) {
    writeBE16(pos, 0xBEDE);
    writeBE16(pos + 2, 1); // 1 x 32-bit word
    writeBE32(pos + 4, 0x10000000 | <u32>seq);
    pos += 8;
  }

  for (let i: i32 = 0; i < payloadBytes; i++) {
    store<u8>(WIRE_BUF + <usize>(pos + i), <u8>((seq ^ <u16>(i * 13 + ch)) & 0xFF));
  }
  return pos + payloadBytes;
}

function appendInterleavedRtcpSr(
  posIn: i32,
  ch: u8,
  ssrc: u32,
  rtpTs: u32,
  pktCnt: u32,
  octCnt: u32
): i32 {
  let pos = posIn;
  // Compound RTCP: SR (28 bytes) + RR (8 bytes) = 36 bytes
  store<u8>(WIRE_BUF + <usize>pos, 0x24);
  store<u8>(WIRE_BUF + <usize>(pos + 1), ch);
  writeBE16(pos + 2, 36);
  pos += 4;

  // SR (PT=200, length=6 words => 28 bytes)
  store<u8>(WIRE_BUF + <usize>pos, 0x80);
  store<u8>(WIRE_BUF + <usize>(pos + 1), 200);
  writeBE16(pos + 2, 6);
  writeBE32(pos + 4, ssrc);
  writeBE32(pos + 8, 0xE89B1234);
  writeBE32(pos + 12, 0x80000000);
  writeBE32(pos + 16, rtpTs);
  writeBE32(pos + 20, pktCnt);
  writeBE32(pos + 24, octCnt);
  pos += 28;

  // RR (PT=201, length=1 word => 8 bytes)
  store<u8>(WIRE_BUF + <usize>pos, 0x80);
  store<u8>(WIRE_BUF + <usize>(pos + 1), 201);
  writeBE16(pos + 2, 1);
  writeBE32(pos + 4, ssrc ^ 0x11111111);
  return pos + 8;
}

function buildRtspSessionStream(): i32 {
  let p: i32 = 0;

  // 1. OPTIONS + DESCRIBE (with SDP Content-Length body)
  p = appendAscii(
    p,
    "RTSP/2.0 200 OK\r\nCSeq: 1\r\nPublic: OPTIONS, DESCRIBE, SETUP, PLAY, PAUSE, TEARDOWN\r\nServer: GlorpStream/2.0\r\n\r\n"
  );
  const sdpBody =
    "v=0\r\no=- 12345 1 IN IP4 10.0.0.1\r\ns=LiveFeed\r\nm=video 0 RTP/AVP 96\r\na=rtpmap:96 H264/90000\r\nm=audio 0 RTP/AVP 97\r\na=rtpmap:97 opus/48000/2\r\n";
  p = appendAscii(
    p,
    "RTSP/2.0 200 OK\r\nCSeq: 2\r\nContent-Type: application/sdp\r\nContent-Length: " +
      sdpBody.length.toString() +
      "\r\n\r\n" +
      sdpBody
  );

  // 2. SETUP video (interleaved=0-1) & SETUP audio (interleaved=2-3) & PLAY
  p = appendAscii(
    p,
    "RTSP/2.0 200 OK\r\nCSeq: 3\r\nSession: 90817263;timeout=45\r\nTransport: RTP/AVP/TCP;unicast;interleaved=0-1;ssrc=12345678\r\n\r\n"
  );
  p = appendAscii(
    p,
    "RTSP/2.0 200 OK\r\nCSeq: 4\r\nSession: 90817263;timeout=45\r\nTransport: RTP/AVP/TCP;unicast;interleaved=2-3;ssrc=87654321\r\n\r\n"
  );
  p = appendAscii(
    p,
    "RTSP/2.0 200 OK\r\nCSeq: 5\r\nSession: 90817263\r\nRange: npt=0.000-\r\nRTP-Info: url=rtsp://cam.local/stream/track1;seq=100;rtptime=90000\r\n\r\n"
  );

  // 3. Interleaved RTP/RTCP media frames across channels 0..3
  let vidSeq: u16 = 100;
  let audSeq: u16 = 500;
  let vidTs: u32 = 90000;
  let audTs: u32 = 48000;

  for (let i: i32 = 0; i < 64; i++) {
    p = appendInterleavedRtp(
      p,
      0,
      96,
      (i & 3) == 3,
      (i & 7) == 0,
      vidSeq,
      vidTs,
      0x12345678,
      96 + (i & 31)
    );
    vidSeq++;
    vidTs += 3000;

    p = appendInterleavedRtp(
      p,
      2,
      97,
      true,
      false,
      audSeq,
      audTs,
      0x87654321,
      48 + (i & 15)
    );
    audSeq++;
    audTs += 960;

    if ((i & 15) == 15) {
      p = appendInterleavedRtcpSr(p, 1, 0x12345678, vidTs, <u32>(i + 1), <u32>((i + 1) * 112));
      p = appendInterleavedRtcpSr(p, 3, 0x87654321, audTs, <u32>(i + 1), <u32>((i + 1) * 56));
    }
  }

  // 4. PAUSE & TEARDOWN responses
  p = appendAscii(p, "RTSP/2.0 200 OK\r\nCSeq: 6\r\nSession: 90817263\r\n\r\n");
  p = appendAscii(p, "RTSP/2.0 200 OK\r\nCSeq: 7\r\nSession: 90817263\r\n\r\n");
  return p;
}

export function benchmark(): u64 {
  gDemux.reset();
  const totalLen = buildRtspSessionStream();

  // Feed stream in variable-size TCP chunks (37..113 bytes) to exercise split-frame reassembly
  let off: i32 = 0;
  let step: i32 = 0;
  while (off < totalLen) {
    const chunk = 37 + ((step * 29) & 63);
    const take = off + chunk <= totalLen ? chunk : totalLen - off;
    if (!gDemux.feedChunk(WIRE_BUF + <usize>off, take)) {
      return 0xDEAD0001;
    }
    off += take;
    step++;
  }

  if (gDemux.rtspMsgCount != 7 || gDemux.rtpPktCount != 128 || gDemux.rtcpPktCount != 16) {
    return 0xDEAD0002;
  }

  let h = gDemux.checksum;
  for (let ch: i32 = 0; ch < 4; ch++) {
    h = (h ^ <u64>gDemux.getChannelPkts(ch)) * 1099511628211;
  }
  return h ^ (<u64>gDemux.sessionTimeout << 32);
}
