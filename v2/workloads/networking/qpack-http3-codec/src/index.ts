import "./abort";
import { fnv64 } from "./prefix_int";
import { MAX_HEADERS_PER_SEC, QpackEngine } from "./codec";

const IN_NAMES: usize = memory.data(MAX_HEADERS_PER_SEC * 128);
const IN_VALS: usize = memory.data(MAX_HEADERS_PER_SEC * 256);
const IN_NLENS: usize = memory.data(MAX_HEADERS_PER_SEC * 4);
const IN_VLENS: usize = memory.data(MAX_HEADERS_PER_SEC * 4);

const ENC_STREAM: usize = memory.data(16384);
const DEC_STREAM: usize = memory.data(8192);
const SEC_BUF: usize = memory.data(4096);
const PENDING_SECS: usize = memory.data(8 * 4096);
const PENDING_LENS: usize = memory.data(8 * 4);
const PENDING_SIDS: usize = memory.data(8 * 4);

const gEngine = new QpackEngine();

function writeHdrStr(dst: usize, s: string): i32 {
  const n = s.length;
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(dst + <usize>i, <u8>s.charCodeAt(i));
  }
  return n;
}

function setHeader(idx: i32, name: string, val: string): void {
  const nl = writeHdrStr(IN_NAMES + <usize>(idx * 128), name);
  const vl = writeHdrStr(IN_VALS + <usize>(idx * 256), val);
  store<i32>(IN_NLENS + <usize>(idx << 2), nl);
  store<i32>(IN_VLENS + <usize>(idx << 2), vl);
}

function buildStreamHeaders(streamIdx: i32): i32 {
  const methods = ["GET", "POST", "PUT", "DELETE", "OPTIONS"];
  const hosts = ["api.glorp.internal", "cdn.edge-mesh.net", "ingest.telemetry.io"];
  const paths = [
    "/",
    "/v2/telemetry/batch?region=us-west-2",
    "/assets/wasm/runtime-v2.wasm",
    "/graphql?op=getClusterStatus&shard=" + (streamIdx & 7).toString(),
  ];

  setHeader(0, ":method", methods[streamIdx % methods.length]);
  setHeader(1, ":scheme", "https");
  setHeader(2, ":authority", hosts[streamIdx % hosts.length]);
  setHeader(3, ":path", paths[streamIdx % paths.length]);
  setHeader(4, "accept", "application/json");
  setHeader(5, "accept-encoding", "gzip, deflate, br");
  setHeader(6, "user-agent", "glorp-h3-client/2.0 (wasm2-simd)");
  setHeader(7, "x-request-id", "req-" + (10000 + streamIdx * 37).toString());
  setHeader(8, "x-tenant-tier", (streamIdx & 3) == 0 ? "enterprise" : "standard");
  setHeader(9, "cache-control", (streamIdx & 1) == 0 ? "no-cache" : "max-age=604800");
  setHeader(10, "cookie", "sid=sess_" + (streamIdx & 15).toString() + "; ab=v2");
  setHeader(11, "authorization", "Bearer tok_glorp_" + ((streamIdx * 97) & 255).toString());
  return 12;
}

export function benchmark(): u64 {
  gEngine.reset(4096);

  // Run 48 HTTP/3 streams in batches of 4, delivering header blocks BEFORE encoder stream
  // instructions on alternating batches to exercise QPACK blocked-stream queuing & resumption!
  let encOff: i32 = 0;
  let decOff: i32 = 0;

  // Initial Set Dynamic Table Capacity = 4096 (31 + 97 + 3968)
  store<u8>(ENC_STREAM, 0x3F);
  store<u8>(ENC_STREAM + 1, 0xE1);
  store<u8>(ENC_STREAM + 2, 0x1F);
  encOff = 3;
  gEngine.encDyn.setCapacity(4096);
  decOff = gEngine.processEncoderStream(ENC_STREAM, encOff, DEC_STREAM, decOff);
  gEngine.processDecoderStream(DEC_STREAM, decOff);
  encOff = 0;
  decOff = 0;

  for (let batch: i32 = 0; batch < 12; batch++) {
    encOff = 0;
    const batchOutOfOrder = (batch & 1) == 1;
    let pendingCnt: i32 = 0;

    for (let s: i32 = 0; s < 4; s++) {
      const streamIdx = batch * 4 + s;
      const streamId = streamIdx * 4; // client-initiated bidi HTTP/3 stream IDs: 0, 4, 8, ...
      const hdrCount = buildStreamHeaders(streamIdx);

      const packed = gEngine.encodeHeaderSection(
        streamId,
        IN_NAMES,
        IN_NLENS,
        IN_VALS,
        IN_VLENS,
        hdrCount,
        ENC_STREAM,
        encOff,
        SEC_BUF,
        true // allow speculative dynamic references
      );
      const secLen = <i32>(packed >> 32);
      encOff = <i32>(packed & 0xFFFFFFFF);

      if (batchOutOfOrder) {
        // Queue section for decoder BEFORE encoder instructions arrive (triggers blocked streams!)
        const pOff = PENDING_SECS + <usize>(pendingCnt * 4096);
        memory.copy(pOff, SEC_BUF, <usize>secLen);
        store<i32>(PENDING_LENS + <usize>(pendingCnt << 2), secLen);
        store<i32>(PENDING_SIDS + <usize>(pendingCnt << 2), streamId);
        pendingCnt++;
      } else {
        // Deliver encoder instructions first, then field section
        if (encOff > 0) {
          decOff = gEngine.processEncoderStream(ENC_STREAM, encOff, DEC_STREAM, decOff);
          encOff = 0;
        }
        const nextDec = gEngine.submitFieldSection(streamId, SEC_BUF, secLen, DEC_STREAM, decOff);
        if (nextDec < 0) return 0xDEAD0001;
        decOff = nextDec;
      }
    }

    if (batchOutOfOrder) {
      // Deliver blocked header sections first
      for (let p: i32 = 0; p < pendingCnt; p++) {
        const sid = load<i32>(PENDING_SIDS + <usize>(p << 2));
        const slen = load<i32>(PENDING_LENS + <usize>(p << 2));
        const pOff = PENDING_SECS + <usize>(p * 4096);
        const nextDec = gEngine.submitFieldSection(sid, pOff, slen, DEC_STREAM, decOff);
        if (nextDec < 0) return 0xDEAD0002;
        decOff = nextDec;
      }
      // Cancel one stream occasionally before encoder stream catches up
      if ((batch % 4) == 3 && pendingCnt > 0) {
        const cancelSid = load<i32>(PENDING_SIDS);
        decOff = gEngine.cancelStream(cancelSid, DEC_STREAM, decOff);
      }
      // Now deliver encoder instructions -> automatically resumes all remaining blocked streams!
      if (encOff > 0) {
        decOff = gEngine.processEncoderStream(ENC_STREAM, encOff, DEC_STREAM, decOff);
      }
    }

    // Deliver decoder acknowledgments/cancellations back to encoder to advance KRC
    if (decOff > 0) {
      gEngine.processDecoderStream(DEC_STREAM, decOff);
      decOff = 0;
    }
  }

  if (gEngine.blockedCount == 0 || gEngine.resumedCount == 0 || gEngine.decodedSections < 40) {
    return 0xDEAD0003;
  }

  let h = gEngine.checksum;
  h = fnv64(h, <u64>gEngine.decodedSections);
  h = fnv64(h, <u64>gEngine.decodedHeaders);
  h = fnv64(h, <u64>gEngine.blockedCount);
  h = fnv64(h, <u64>gEngine.resumedCount);
  h = fnv64(h, <u64>gEngine.ackCount);
  h = fnv64(h, <u64>gEngine.cancelCount);
  h = fnv64(h, <u64>gEngine.encDyn.knownReceivedCount);
  h = fnv64(h, <u64>gEngine.decDyn.insertCount);
  return h;
}
