import {
  copyBytes,
  decodePrefixInt,
  encodePrefixInt,
  fnv64,
} from "./prefix_int";
import { huffmanDecode, huffmanEncode, huffmanEncodedLen } from "./huffman";
import {
  findStatic,
  initStaticTable,
  STATIC_TABLE_COUNT,
  staticNameLen,
  staticNamePtr,
  staticValLen,
  staticValPtr,
} from "./static_table";
import { DynamicTable, DYN_MEM_SIZE } from "./dynamic_table";

export const MAX_HEADERS_PER_SEC: i32 = 24;
export const MAX_BLOCKED_STREAMS: i32 = 32;
export const MAX_STREAM_SECTIONS: i32 = 64;

// Flat Header representation in scratch memory:
// [nameLen(u16), valLen(u16), nameBytes..., valBytes...]
const SCRATCH_STR: usize = memory.data(2048);
const SCRATCH_STR2: usize = memory.data(2048);
const DECODED_NAMES: usize = memory.data(MAX_HEADERS_PER_SEC * 128);
const DECODED_VALS: usize = memory.data(MAX_HEADERS_PER_SEC * 256);
const DECODED_NLENS: usize = memory.data(MAX_HEADERS_PER_SEC * 4);
const DECODED_VLENS: usize = memory.data(MAX_HEADERS_PER_SEC * 4);

// Stream section table tracking unacked Required Insert Count per stream (64 entries x 12 bytes)
// [streamId(i32), reqInsertCount(i32), active(i32)]
const ENC_SECTIONS: usize = memory.data(MAX_STREAM_SECTIONS * 12);

// Blocked streams table (32 entries x 16 bytes) + 32 x 2048 byte payload buffer
// [streamId(i32), reqInsertCount(i32), dataLen(i32), active(i32)]
const BLOCKED_META: usize = memory.data(MAX_BLOCKED_STREAMS * 16);
const BLOCKED_DATA: usize = memory.data(MAX_BLOCKED_STREAMS * 2048);

const ENC_DYN_MEM: usize = memory.data(DYN_MEM_SIZE);
const DEC_DYN_MEM: usize = memory.data(DYN_MEM_SIZE);

export class QpackEngine {
  encDyn: DynamicTable;
  decDyn: DynamicTable;
  maxEntries: i32 = 128; // capacity / 32 = 4096 / 32
  blockedCount: i32 = 0;
  resumedCount: i32 = 0;
  ackCount: i32 = 0;
  cancelCount: i32 = 0;
  decodedSections: i32 = 0;
  decodedHeaders: i32 = 0;
  checksum: u64 = 14695981039346656037;

  constructor() {
    this.encDyn = new DynamicTable(ENC_DYN_MEM);
    this.decDyn = new DynamicTable(DEC_DYN_MEM);
    this.reset(4096);
  }

  reset(cap: i32): void {
    initStaticTable();
    this.encDyn.reset(cap);
    this.decDyn.reset(cap);
    this.maxEntries = cap / 32;
    this.blockedCount = 0;
    this.resumedCount = 0;
    this.ackCount = 0;
    this.cancelCount = 0;
    this.decodedSections = 0;
    this.decodedHeaders = 0;
    this.checksum = 14695981039346656037;
    memory.fill(ENC_SECTIONS, 0, <usize>(MAX_STREAM_SECTIONS * 12));
    memory.fill(BLOCKED_META, 0, <usize>(MAX_BLOCKED_STREAMS * 16));
  }

  private encodeRIC(reqIC: i32): i32 {
    if (reqIC == 0) return 0;
    return (reqIC % (2 * this.maxEntries)) + 1;
  }

  private decodeRIC(encRIC: i32): i32 {
    if (encRIC == 0) return 0;
    const fullRange = 2 * this.maxEntries;
    if (encRIC > fullRange) return -1;
    const maxVal = this.decDyn.insertCount + this.maxEntries;
    const maxWrapped = (maxVal / fullRange) * fullRange;
    let ric = maxWrapped + encRIC - 1;
    if (ric > maxVal) {
      if (ric <= fullRange) return -1;
      ric -= fullRange;
    }
    if (ric == 0) return -1;
    return ric;
  }

  private writeStrLit(
    buf: usize,
    off: i32,
    firstMask: u8,
    huffBit: u8,
    prefixBits: i32,
    strPtr: usize,
    strLen: i32
  ): i32 {
    const hLen = huffmanEncodedLen(strPtr, strLen);
    if (hLen < strLen) {
      const next = encodePrefixInt(buf, off, firstMask | huffBit, prefixBits, <u32>hLen);
      huffmanEncode(strPtr, strLen, buf + <usize>next);
      return next + hLen;
    } else {
      const next = encodePrefixInt(buf, off, firstMask, prefixBits, <u32>strLen);
      copyBytes(buf + <usize>next, strPtr, strLen);
      return next + strLen;
    }
  }

  // Encodes a header list for `streamId`, appending any encoder instructions to `encStream`
  // and writing the encoded field section to `secOut`.
  // Returns packed u64: (secLen << 32) | newEncStreamLen.
  encodeHeaderSection(
    streamId: i32,
    namesPtr: usize,
    nLensPtr: usize,
    valsPtr: usize,
    vLensPtr: usize,
    count: i32,
    encStream: usize,
    encOffIn: i32,
    secOut: usize,
    allowSpeculative: bool
  ): u64 {
    let encOff = encOffIn;
    const base = this.encDyn.insertCount;
    let reqIC: i32 = 0;
    let minRefAbs: i32 = 0x7FFFFFFF;

    // Temporary encoded lines written at secOut + 16, then prefixed with RIC + DeltaBase
    let lineOff: i32 = 16;

    for (let i: i32 = 0; i < count; i++) {
      const nPtr = namesPtr + <usize>(i * 128);
      const nLen = load<i32>(nLensPtr + <usize>(i << 2));
      const vPtr = valsPtr + <usize>(i * 256);
      const vLen = load<i32>(vLensPtr + <usize>(i << 2));

      // 1. Static table exact match
      const st = findStatic(nPtr, nLen, vPtr, vLen);
      if (st >= (1 << 16)) {
        const sIdx = st & 0xFFFF;
        lineOff = encodePrefixInt(secOut, lineOff, 0xC0, 6, <u32>sIdx); // Indexed Static (11xxxxxx)
        continue;
      }

      // 2. Dynamic table lookup (only reference entries <= KRC unless speculative)
      const dl = this.encDyn.lookup(nPtr, nLen, vPtr, vLen);
      if (dl >= (1 << 24)) {
        const absIdx = dl & 0xFFFFFF;
        if (allowSpeculative || absIdx < this.encDyn.knownReceivedCount) {
          if (absIdx + 1 > reqIC) reqIC = absIdx + 1;
          if (absIdx < minRefAbs) minRefAbs = absIdx;
          if (absIdx < base) {
            lineOff = encodePrefixInt(secOut, lineOff, 0x80, 6, <u32>(base - absIdx - 1));
          } else {
            lineOff = encodePrefixInt(secOut, lineOff, 0x10, 4, <u32>(absIdx - base));
          }
          continue;
        }
      }

      // 3. Consider inserting dynamic entry without evicting entries referenced in this section
      if (nLen + vLen + 32 <= 512 && this.encDyn.canInsert(nLen, vLen, true, minRefAbs)) {
        if (st >= 0) {
          // Insert With Name Reference (Static)
          encOff = encodePrefixInt(encStream, encOff, 0xC0, 6, <u32>st);
          encOff = this.writeStrLit(encStream, encOff, 0x00, 0x80, 7, vPtr, vLen);
        } else {
          // Insert With Literal Name
          encOff = this.writeStrLit(encStream, encOff, 0x40, 0x20, 5, nPtr, nLen);
          encOff = this.writeStrLit(encStream, encOff, 0x00, 0x80, 7, vPtr, vLen);
        }
        const newAbs = this.encDyn.insert(nPtr, nLen, vPtr, vLen);
        if (newAbs >= 0) {
          if (allowSpeculative) {
            if (newAbs + 1 > reqIC) reqIC = newAbs + 1;
            if (newAbs < minRefAbs) minRefAbs = newAbs;
            lineOff = encodePrefixInt(secOut, lineOff, 0x10, 4, <u32>(newAbs - base)); // Post-base indexed
            continue;
          } else if (st >= 0) {
            lineOff = encodePrefixInt(secOut, lineOff, 0x50, 4, <u32>st); // Literal w/ static name ref
            lineOff = this.writeStrLit(secOut, lineOff, 0x00, 0x80, 7, vPtr, vLen);
            continue;
          }
        }
      }

      // 4. Fallback literal with static name ref or literal name
      if (st >= 0) {
        lineOff = encodePrefixInt(secOut, lineOff, 0x50, 4, <u32>st);
        lineOff = this.writeStrLit(secOut, lineOff, 0x00, 0x80, 7, vPtr, vLen);
      } else {
        lineOff = this.writeStrLit(secOut, lineOff, 0x20, 0x08, 3, nPtr, nLen);
        lineOff = this.writeStrLit(secOut, lineOff, 0x00, 0x80, 7, vPtr, vLen);
      }
    }

    // Encode Prefix (Required Insert Count + Sign/DeltaBase)
    let hdrOff: i32 = 0;
    const encRIC = this.encodeRIC(reqIC);
    hdrOff = encodePrefixInt(SCRATCH_STR, hdrOff, 0x00, 8, <u32>encRIC);
    if (reqIC <= base) {
      hdrOff = encodePrefixInt(SCRATCH_STR, hdrOff, 0x00, 7, <u32>(base - reqIC));
    } else {
      hdrOff = encodePrefixInt(SCRATCH_STR, hdrOff, 0x80, 7, <u32>(reqIC - base - 1));
    }

    // Shift body lines right after header prefix using bulk memory.copy
    const bodyLen = lineOff - 16;
    copyBytes(secOut, SCRATCH_STR, hdrOff);
    memory.copy(secOut + <usize>hdrOff, secOut + 16, <usize>bodyLen);
    const totalSecLen = hdrOff + bodyLen;

    // Record section in stream section table for KRC tracking
    if (reqIC > 0) {
      const slot = streamId & (MAX_STREAM_SECTIONS - 1);
      const sp = ENC_SECTIONS + <usize>(slot * 12);
      store<i32>(sp + 0, streamId);
      store<i32>(sp + 4, reqIC);
      store<i32>(sp + 8, 1);
    }

    return (<u64>(<u32>totalSecLen) << 32) | <u64>(<u32>encOff);
  }

  private readStrLit(
    buf: usize,
    posIn: i32,
    end: i32,
    huffMask: u8,
    prefixBits: i32,
    dst: usize,
    maxDst: i32
  ): u64 {
    if (posIn >= end) return (<u64>0xFFFFFFFF << 32);
    const isHuff = (load<u8>(buf + <usize>posIn) & huffMask) != 0;
    const res = decodePrefixInt(buf, posIn, end, prefixBits);
    const nextPos = <i32>(res >> 32);
    const slen = <i32>(res & 0xFFFFFFFF);
    if (nextPos < 0 || nextPos + slen > end) return (<u64>0xFFFFFFFF << 32);
    let outLen: i32 = slen;
    if (isHuff) {
      outLen = huffmanDecode(buf + <usize>nextPos, slen, dst, maxDst);
      if (outLen < 0) return (<u64>0xFFFFFFFF << 32);
    } else {
      if (slen > maxDst) return (<u64>0xFFFFFFFF << 32);
      copyBytes(dst, buf + <usize>nextPos, slen);
    }
    return (<u64>(<u32>(nextPos + slen)) << 32) | <u64>(<u32>outLen);
  }

  // Processes encoder stream instructions on decoder side, returning new decoder stream bytes written.
  processEncoderStream(
    encStream: usize,
    encLen: i32,
    decStream: usize,
    decOffIn: i32
  ): i32 {
    let pos: i32 = 0;
    let decOff = decOffIn;
    const prevIC = this.decDyn.insertCount;

    while (pos < encLen) {
      const b = load<u8>(encStream + <usize>pos);
      if ((b & 0x80) != 0) {
        // Insert With Name Reference (1Txxxxxx)
        const isStatic = (b & 0x40) != 0;
        const rIdx = decodePrefixInt(encStream, pos, encLen, 6);
        pos = <i32>(rIdx >> 32);
        const idx = <i32>(rIdx & 0xFFFFFFFF);
        if (pos < 0) break;

        const rVal = this.readStrLit(encStream, pos, encLen, 0x80, 7, SCRATCH_STR2, 2048);
        pos = <i32>(rVal >> 32);
        const vLen = <i32>(rVal & 0xFFFFFFFF);
        if (pos < 0) break;

        if (isStatic) {
          this.decDyn.insert(staticNamePtr(idx), staticNameLen(idx), SCRATCH_STR2, vLen);
        } else {
          const absIdx = this.decDyn.insertCount - 1 - idx;
          if (this.decDyn.isLive(absIdx)) {
            const nLen = this.decDyn.entryNameLen(absIdx);
            copyBytes(SCRATCH_STR, this.decDyn.entryNamePtr(absIdx), nLen);
            this.decDyn.insert(SCRATCH_STR, nLen, SCRATCH_STR2, vLen);
          }
        }
      } else if ((b & 0x40) != 0) {
        // Insert With Literal Name (01Hxxxxx)
        const rName = this.readStrLit(encStream, pos, encLen, 0x20, 5, SCRATCH_STR, 2048);
        pos = <i32>(rName >> 32);
        const nLen = <i32>(rName & 0xFFFFFFFF);
        if (pos < 0) break;

        const rVal = this.readStrLit(encStream, pos, encLen, 0x80, 7, SCRATCH_STR2, 2048);
        pos = <i32>(rVal >> 32);
        const vLen = <i32>(rVal & 0xFFFFFFFF);
        if (pos < 0) break;

        this.decDyn.insert(SCRATCH_STR, nLen, SCRATCH_STR2, vLen);
      } else if ((b & 0x20) != 0) {
        // Set Dynamic Table Capacity (001xxxxx)
        const rCap = decodePrefixInt(encStream, pos, encLen, 5);
        pos = <i32>(rCap >> 32);
        const cap = <i32>(rCap & 0xFFFFFFFF);
        if (pos < 0) break;
        this.decDyn.setCapacity(cap);
      } else {
        // Duplicate (000xxxxx)
        const rDup = decodePrefixInt(encStream, pos, encLen, 5);
        pos = <i32>(rDup >> 32);
        const rel = <i32>(rDup & 0xFFFFFFFF);
        if (pos < 0) break;
        const absIdx = this.decDyn.insertCount - 1 - rel;
        if (this.decDyn.isLive(absIdx)) {
          const nLen = this.decDyn.entryNameLen(absIdx);
          const vLen = this.decDyn.entryValLen(absIdx);
          copyBytes(SCRATCH_STR, this.decDyn.entryNamePtr(absIdx), nLen);
          copyBytes(SCRATCH_STR2, this.decDyn.entryValPtr(absIdx), vLen);
          this.decDyn.insert(SCRATCH_STR, nLen, SCRATCH_STR2, vLen);
        }
      }
    }

    const deltaIC = this.decDyn.insertCount - prevIC;
    if (deltaIC > 0) {
      // Emit Insert Count Increment (00xxxxxx)
      decOff = encodePrefixInt(decStream, decOff, 0x00, 6, <u32>deltaIC);
      // Resume any blocked streams whose RequiredInsertCount is now satisfied
      decOff = this.resumeBlockedStreams(decStream, decOff);
    }
    return decOff;
  }

  private decodeReadySection(
    streamId: i32,
    secBuf: usize,
    secLen: i32,
    decStream: usize,
    decOffIn: i32
  ): i32 {
    let pos: i32 = 0;
    const rRic = decodePrefixInt(secBuf, pos, secLen, 8);
    pos = <i32>(rRic >> 32);
    const encRic = <i32>(rRic & 0xFFFFFFFF);
    if (pos < 0) return -101;
    const ric = this.decodeRIC(encRic);
    if (ric < 0) return -102;

    if (pos >= secLen) return -103;
    const sign = (load<u8>(secBuf + <usize>pos) & 0x80) != 0;
    const rDb = decodePrefixInt(secBuf, pos, secLen, 7);
    pos = <i32>(rDb >> 32);
    const deltaBase = <i32>(rDb & 0xFFFFFFFF);
    if (pos < 0) return -104;
    const base = sign ? (ric - deltaBase - 1) : (ric + deltaBase);

    let hCount: i32 = 0;
    while (pos < secLen && hCount < MAX_HEADERS_PER_SEC) {
      const b = load<u8>(secBuf + <usize>pos);
      const nDst = DECODED_NAMES + <usize>(hCount * 128);
      const vDst = DECODED_VALS + <usize>(hCount * 256);
      let nLen: i32 = 0;
      let vLen: i32 = 0;

      if ((b & 0x80) != 0) {
        // Indexed Field Line (1Txxxxxx)
        const isStatic = (b & 0x40) != 0;
        const rIdx = decodePrefixInt(secBuf, pos, secLen, 6);
        pos = <i32>(rIdx >> 32);
        const idx = <i32>(rIdx & 0xFFFFFFFF);
        if (pos < 0) return -105;
        if (isStatic) {
          if (idx >= STATIC_TABLE_COUNT) return -106;
          nLen = staticNameLen(idx);
          vLen = staticValLen(idx);
          copyBytes(nDst, staticNamePtr(idx), nLen);
          copyBytes(vDst, staticValPtr(idx), vLen);
        } else {
          const absIdx = base - 1 - idx;
          if (!this.decDyn.isLive(absIdx)) return -107;
          nLen = this.decDyn.entryNameLen(absIdx);
          vLen = this.decDyn.entryValLen(absIdx);
          copyBytes(nDst, this.decDyn.entryNamePtr(absIdx), nLen);
          copyBytes(vDst, this.decDyn.entryValPtr(absIdx), vLen);
        }
      } else if ((b & 0x40) != 0) {
        // Literal Field Line With Name Reference (01NTxxxx)
        const isStatic = (b & 0x10) != 0;
        const rIdx = decodePrefixInt(secBuf, pos, secLen, 4);
        pos = <i32>(rIdx >> 32);
        const idx = <i32>(rIdx & 0xFFFFFFFF);
        if (pos < 0) return -108;
        if (isStatic) {
          nLen = staticNameLen(idx);
          copyBytes(nDst, staticNamePtr(idx), nLen);
        } else {
          const absIdx = base - 1 - idx;
          if (!this.decDyn.isLive(absIdx)) return -109;
          nLen = this.decDyn.entryNameLen(absIdx);
          copyBytes(nDst, this.decDyn.entryNamePtr(absIdx), nLen);
        }
        const rVal = this.readStrLit(secBuf, pos, secLen, 0x80, 7, vDst, 256);
        pos = <i32>(rVal >> 32);
        vLen = <i32>(rVal & 0xFFFFFFFF);
        if (pos < 0) return -110;
      } else if ((b & 0x20) != 0) {
        // Literal Field Line With Literal Name (001NHxxx)
        const rName = this.readStrLit(secBuf, pos, secLen, 0x08, 3, nDst, 128);
        pos = <i32>(rName >> 32);
        nLen = <i32>(rName & 0xFFFFFFFF);
        if (pos < 0) return -111;
        const rVal = this.readStrLit(secBuf, pos, secLen, 0x80, 7, vDst, 256);
        pos = <i32>(rVal >> 32);
        vLen = <i32>(rVal & 0xFFFFFFFF);
        if (pos < 0) return -112;
      } else if ((b & 0x10) != 0) {
        // Indexed Field Line With Post-Base Index (0001xxxx)
        const rIdx = decodePrefixInt(secBuf, pos, secLen, 4);
        pos = <i32>(rIdx >> 32);
        const idx = <i32>(rIdx & 0xFFFFFFFF);
        if (pos < 0) return -113;
        const absIdx = base + idx;
        if (!this.decDyn.isLive(absIdx)) return -114;
        nLen = this.decDyn.entryNameLen(absIdx);
        vLen = this.decDyn.entryValLen(absIdx);
        copyBytes(nDst, this.decDyn.entryNamePtr(absIdx), nLen);
        copyBytes(vDst, this.decDyn.entryValPtr(absIdx), vLen);
      } else {
        // Literal Field Line With Post-Base Name Reference (0000Nxxx)
        const rIdx = decodePrefixInt(secBuf, pos, secLen, 3);
        pos = <i32>(rIdx >> 32);
        const idx = <i32>(rIdx & 0xFFFFFFFF);
        if (pos < 0) return -115;
        const absIdx = base + idx;
        if (!this.decDyn.isLive(absIdx)) return -116;
        nLen = this.decDyn.entryNameLen(absIdx);
        copyBytes(nDst, this.decDyn.entryNamePtr(absIdx), nLen);
        const rVal = this.readStrLit(secBuf, pos, secLen, 0x80, 7, vDst, 256);
        pos = <i32>(rVal >> 32);
        vLen = <i32>(rVal & 0xFFFFFFFF);
        if (pos < 0) return -1;
      }

      store<i32>(DECODED_NLENS + <usize>(hCount << 2), nLen);
      store<i32>(DECODED_VLENS + <usize>(hCount << 2), vLen);
      this.checksum = fnv64(this.checksum, <u64>((nLen << 16) | vLen));
      for (let k: i32 = 0; k < nLen; k++) {
        this.checksum = fnv64(this.checksum, <u64>load<u8>(nDst + <usize>k));
      }
      for (let k: i32 = 0; k < vLen; k++) {
        this.checksum = fnv64(this.checksum, <u64>load<u8>(vDst + <usize>k));
      }
      hCount++;
    }

    this.decodedSections++;
    this.decodedHeaders += hCount;

    let decOff = decOffIn;
    if (ric > 0) {
      // Emit Section Acknowledgment (1xxxxxxx)
      decOff = encodePrefixInt(decStream, decOff, 0x80, 7, <u32>streamId);
    }
    return decOff;
  }

  // Submits a field section to decoder; blocks if RequiredInsertCount > decDyn.insertCount.
  // Returns new decOff (or -1 on error).
  submitFieldSection(
    streamId: i32,
    secBuf: usize,
    secLen: i32,
    decStream: usize,
    decOffIn: i32
  ): i32 {
    const rRic = decodePrefixInt(secBuf, 0, secLen, 8);
    const encRic = <i32>(rRic & 0xFFFFFFFF);
    const ric = this.decodeRIC(encRic);
    if (ric < 0) return -1;

    if (ric > this.decDyn.insertCount) {
      // Park into blocked streams table
      for (let slot: i32 = 0; slot < MAX_BLOCKED_STREAMS; slot++) {
        const mp = BLOCKED_META + <usize>(slot * 16);
        if (load<i32>(mp + 12) == 0) {
          store<i32>(mp + 0, streamId);
          store<i32>(mp + 4, ric);
          store<i32>(mp + 8, secLen);
          store<i32>(mp + 12, 1);
          copyBytes(BLOCKED_DATA + <usize>(slot * 2048), secBuf, secLen);
          this.blockedCount++;
          return decOffIn;
        }
      }
      return -1;
    }

    return this.decodeReadySection(streamId, secBuf, secLen, decStream, decOffIn);
  }

  resumeBlockedStreams(decStream: usize, decOffIn: i32): i32 {
    let decOff = decOffIn;
    for (let slot: i32 = 0; slot < MAX_BLOCKED_STREAMS; slot++) {
      const mp = BLOCKED_META + <usize>(slot * 16);
      if (load<i32>(mp + 12) == 1) {
        const ric = load<i32>(mp + 4);
        if (ric <= this.decDyn.insertCount) {
          const streamId = load<i32>(mp + 0);
          const secLen = load<i32>(mp + 8);
          store<i32>(mp + 12, 0);
          this.resumedCount++;
          const next = this.decodeReadySection(
            streamId,
            BLOCKED_DATA + <usize>(slot * 2048),
            secLen,
            decStream,
            decOff
          );
          if (next >= 0) decOff = next;
        }
      }
    }
    return decOff;
  }

  cancelStream(streamId: i32, decStream: usize, decOffIn: i32): i32 {
    // Drop if currently blocked on decoder
    for (let slot: i32 = 0; slot < MAX_BLOCKED_STREAMS; slot++) {
      const mp = BLOCKED_META + <usize>(slot * 16);
      if (load<i32>(mp + 12) == 1 && load<i32>(mp + 0) == streamId) {
        store<i32>(mp + 12, 0);
        break;
      }
    }
    this.cancelCount++;
    return encodePrefixInt(decStream, decOffIn, 0x40, 6, <u32>streamId);
  }

  // Processes decoder stream instructions on encoder side to update Known Received Count.
  processDecoderStream(decStream: usize, decLen: i32): void {
    let pos: i32 = 0;
    while (pos < decLen) {
      const b = load<u8>(decStream + <usize>pos);
      if ((b & 0x80) != 0) {
        // Section Acknowledgment (1xxxxxxx)
        const r = decodePrefixInt(decStream, pos, decLen, 7);
        pos = <i32>(r >> 32);
        const streamId = <i32>(r & 0xFFFFFFFF);
        if (pos < 0) break;
        const slot = streamId & (MAX_STREAM_SECTIONS - 1);
        const sp = ENC_SECTIONS + <usize>(slot * 12);
        if (load<i32>(sp + 8) == 1 && load<i32>(sp + 0) == streamId) {
          const ric = load<i32>(sp + 4);
          if (ric > this.encDyn.knownReceivedCount) {
            this.encDyn.knownReceivedCount = ric;
          }
          store<i32>(sp + 8, 0);
        }
        this.ackCount++;
      } else if ((b & 0x40) != 0) {
        // Stream Cancellation (01xxxxxx)
        const r = decodePrefixInt(decStream, pos, decLen, 6);
        pos = <i32>(r >> 32);
        const streamId = <i32>(r & 0xFFFFFFFF);
        if (pos < 0) break;
        const slot = streamId & (MAX_STREAM_SECTIONS - 1);
        const sp = ENC_SECTIONS + <usize>(slot * 12);
        if (load<i32>(sp + 8) == 1 && load<i32>(sp + 0) == streamId) {
          store<i32>(sp + 8, 0);
        }
      } else {
        // Insert Count Increment (00xxxxxx)
        const r = decodePrefixInt(decStream, pos, decLen, 6);
        pos = <i32>(r >> 32);
        const inc = <i32>(r & 0xFFFFFFFF);
        if (pos < 0) break;
        const nextKrc = this.encDyn.knownReceivedCount + inc;
        if (nextKrc <= this.encDyn.insertCount) {
          this.encDyn.knownReceivedCount = nextKrc;
        }
      }
    }
  }
}
