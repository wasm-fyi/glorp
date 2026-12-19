// RFC 1350 / 2347 / 2348 / 2349 / 7440 TFTP Windowed Block State Machine

export const OP_RRQ: u16 = 1;
export const OP_WRQ: u16 = 2;
export const OP_DATA: u16 = 3;
export const OP_ACK: u16 = 4;
export const OP_ERROR: u16 = 5;
export const OP_OACK: u16 = 6;

export const MAX_WINDOW: i32 = 16;
export const SLOT_PAYLOAD_MAX: i32 = 512;
export const MAX_WIRE_PKT: i32 = 520;
export const MAX_FILE_BYTES: i32 = 16384;

// Static linear-memory buffers (zero heap growth across benchmark invocations)
export const gTxWindowPtr: usize = memory.data(MAX_WINDOW * SLOT_PAYLOAD_MAX);
export const gTxSlotLensPtr: usize = memory.data(MAX_WINDOW * 4);
export const gTxSlotBlocksPtr: usize = memory.data(MAX_WINDOW * 2);
export const gTxSlotValidPtr: usize = memory.data(MAX_WINDOW);

export const gSrcFilePtr: usize = memory.data(MAX_FILE_BYTES);
export const gDstFilePtr: usize = memory.data(MAX_FILE_BYTES);
export const gWireBufPtr: usize = memory.data(MAX_WIRE_PKT);

@inline
export function readBe16(ptr: usize): u16 {
  return ((<u16>load<u8>(ptr)) << 8) | (<u16>load<u8>(ptr + 1));
}

@inline
export function writeBe16(ptr: usize, v: u16): void {
  store<u8>(ptr, <u8>((v >> 8) & 0xff));
  store<u8>(ptr + 1, <u8>(v & 0xff));
}

function writeCString(ptr: usize, s: string): usize {
  let off: usize = 0;
  for (let i = 0; i < s.length; i++) {
    store<u8>(ptr + off, <u8>s.charCodeAt(i));
    off++;
  }
  store<u8>(ptr + off, 0);
  return off + 1;
}

function writeUintAscii(ptr: usize, val: u32): usize {
  if (val == 0) {
    store<u8>(ptr, 48); // '0'
    store<u8>(ptr + 1, 0);
    return 2;
  }
  let tmp: u64 = 0;
  let digits: i32 = 0;
  let v = val;
  while (v > 0) {
    tmp = (tmp << 8) | (<u64>(48 + (v % 10)));
    v /= 10;
    digits++;
  }
  for (let i = 0; i < digits; i++) {
    store<u8>(ptr + <usize>i, <u8>((tmp >> (<u64>(i * 8))) & 0xff));
  }
  store<u8>(ptr + <usize>digits, 0);
  return <usize>(digits + 1);
}

function parseUintAsciiSlice(ptr: usize, len: i32): u32 {
  let acc: u32 = 0;
  for (let i = 0; i < len; i++) {
    const c = load<u8>(ptr + <usize>i);
    if (c < 48 || c > 57) return 0;
    acc = acc * 10 + <u32>(c - 48);
  }
  return acc;
}

function strEqualsMem(ptr: usize, len: i32, target: string): bool {
  if (len != target.length) return false;
  for (let i = 0; i < len; i++) {
    let c = load<u8>(ptr + <usize>i);
    if (c >= 65 && c <= 90) c += 32; // ascii lower
    if (c != <u8>target.charCodeAt(i)) return false;
  }
  return true;
}

export class TftpOptions {
  blksize: i32 = 512;
  timeoutSec: i32 = 2;
  windowsize: i32 = 1;
  tsize: u32 = 0;
  hasBlksize: bool = false;
  hasTimeout: bool = false;
  hasWindowsize: bool = false;
  hasTsize: bool = false;
}

export class ParsedPacket {
  opcode: u16 = 0;
  block: u16 = 0;
  errorCode: u16 = 0;
  payloadOffset: usize = 0;
  payloadLen: i32 = 0;
  opts: TftpOptions = new TftpOptions();
  valid: bool = false;
}

export function encodeRequest(
  ptr: usize,
  opcode: u16,
  filename: string,
  mode: string,
  blksize: i32,
  timeoutSec: i32,
  tsize: u32,
  windowsize: i32
): i32 {
  writeBe16(ptr, opcode);
  let off: usize = 2;
  off += writeCString(ptr + off, filename);
  off += writeCString(ptr + off, mode);
  if (blksize > 0) {
    off += writeCString(ptr + off, "blksize");
    off += writeUintAscii(ptr + off, <u32>blksize);
  }
  if (timeoutSec > 0) {
    off += writeCString(ptr + off, "timeout");
    off += writeUintAscii(ptr + off, <u32>timeoutSec);
  }
  if (tsize > 0) {
    off += writeCString(ptr + off, "tsize");
    off += writeUintAscii(ptr + off, tsize);
  }
  if (windowsize > 0) {
    off += writeCString(ptr + off, "windowsize");
    off += writeUintAscii(ptr + off, <u32>windowsize);
  }
  return <i32>off;
}

export function encodeOack(ptr: usize, opts: TftpOptions): i32 {
  writeBe16(ptr, OP_OACK);
  let off: usize = 2;
  if (opts.hasBlksize) {
    off += writeCString(ptr + off, "blksize");
    off += writeUintAscii(ptr + off, <u32>opts.blksize);
  }
  if (opts.hasTimeout) {
    off += writeCString(ptr + off, "timeout");
    off += writeUintAscii(ptr + off, <u32>opts.timeoutSec);
  }
  if (opts.hasTsize) {
    off += writeCString(ptr + off, "tsize");
    off += writeUintAscii(ptr + off, opts.tsize);
  }
  if (opts.hasWindowsize) {
    off += writeCString(ptr + off, "windowsize");
    off += writeUintAscii(ptr + off, <u32>opts.windowsize);
  }
  return <i32>off;
}

export function encodeData(ptr: usize, block: u16, srcPtr: usize, len: i32): i32 {
  writeBe16(ptr, OP_DATA);
  writeBe16(ptr + 2, block);
  for (let i = 0; i < len; i++) {
    store<u8>(ptr + 4 + <usize>i, load<u8>(srcPtr + <usize>i));
  }
  return 4 + len;
}

export function encodeAck(ptr: usize, block: u16): i32 {
  writeBe16(ptr, OP_ACK);
  writeBe16(ptr + 2, block);
  return 4;
}

export function encodeError(ptr: usize, errCode: u16, msg: string): i32 {
  writeBe16(ptr, OP_ERROR);
  writeBe16(ptr + 2, errCode);
  const n = writeCString(ptr + 4, msg);
  return 4 + <i32>n;
}

function parseOptionsTail(ptr: usize, startOff: i32, totalLen: i32, opts: TftpOptions): void {
  let p = startOff;
  while (p < totalLen) {
    const kStart = p;
    while (p < totalLen && load<u8>(ptr + <usize>p) != 0) p++;
    if (p >= totalLen) break;
    const kLen = p - kStart;
    p++; // skip NUL

    const vStart = p;
    while (p < totalLen && load<u8>(ptr + <usize>p) != 0) p++;
    if (p >= totalLen) break;
    const vLen = p - vStart;
    p++; // skip NUL

    const val = parseUintAsciiSlice(ptr + <usize>vStart, vLen);
    if (strEqualsMem(ptr + <usize>kStart, kLen, "blksize")) {
      let b = <i32>val;
      if (b < 8) b = 8;
      if (b > SLOT_PAYLOAD_MAX) b = SLOT_PAYLOAD_MAX;
      opts.blksize = b;
      opts.hasBlksize = true;
    } else if (strEqualsMem(ptr + <usize>kStart, kLen, "timeout")) {
      let t = <i32>val;
      if (t < 1) t = 1;
      if (t > 255) t = 255;
      opts.timeoutSec = t;
      opts.hasTimeout = true;
    } else if (strEqualsMem(ptr + <usize>kStart, kLen, "windowsize")) {
      let w = <i32>val;
      if (w < 1) w = 1;
      if (w > MAX_WINDOW) w = MAX_WINDOW;
      opts.windowsize = w;
      opts.hasWindowsize = true;
    } else if (strEqualsMem(ptr + <usize>kStart, kLen, "tsize")) {
      opts.tsize = val;
      opts.hasTsize = true;
    }
  }
}

export function decodePacket(ptr: usize, len: i32, out: ParsedPacket): bool {
  out.valid = false;
  out.payloadLen = 0;
  out.opts.hasBlksize = false;
  out.opts.hasTimeout = false;
  out.opts.hasWindowsize = false;
  out.opts.hasTsize = false;
  out.opts.blksize = 512;
  out.opts.timeoutSec = 2;
  out.opts.windowsize = 1;
  out.opts.tsize = 0;

  if (len < 4) return false;
  const op = readBe16(ptr);
  out.opcode = op;

  if (op == OP_DATA) {
    out.block = readBe16(ptr + 2);
    out.payloadOffset = ptr + 4;
    out.payloadLen = len - 4;
    out.valid = true;
    return true;
  }
  if (op == OP_ACK) {
    out.block = readBe16(ptr + 2);
    out.valid = true;
    return true;
  }
  if (op == OP_ERROR) {
    out.errorCode = readBe16(ptr + 2);
    out.valid = true;
    return true;
  }
  if (op == OP_OACK) {
    parseOptionsTail(ptr, 2, len, out.opts);
    out.valid = true;
    return true;
  }
  if (op == OP_RRQ || op == OP_WRQ) {
    let p = 2;
    while (p < len && load<u8>(ptr + <usize>p) != 0) p++;
    if (p >= len) return false;
    p++;
    while (p < len && load<u8>(ptr + <usize>p) != 0) p++;
    if (p >= len) return false;
    p++;
    parseOptionsTail(ptr, p, len, out.opts);
    out.valid = true;
    return true;
  }
  return false;
}

export class TftpSenderFsm {
  blksize: i32 = 512;
  windowsize: i32 = 4;
  timeoutTicks: i32 = 2;
  fileLen: i32 = 0;
  totalBlocks: u16 = 0;

  baseBlock: u16 = 1;
  nextSendBlock: u16 = 1;
  highestAcked: u16 = 0;
  lastAckSeen: u16 = 0;
  dupAcksSuppressed: u32 = 0;
  timeoutsTriggered: u32 = 0;
  retransmittedPkts: u32 = 0;
  packetsSent: u32 = 0;
  ticksSinceProgress: i32 = 0;
  retriesOnBase: i32 = 0;
  done: bool = false;
  aborted: bool = false;

  reset(fileLen: i32, blksize: i32, windowsize: i32, timeoutTicks: i32): void {
    this.blksize = blksize;
    this.windowsize = windowsize > MAX_WINDOW ? MAX_WINDOW : windowsize;
    this.timeoutTicks = timeoutTicks;
    this.fileLen = fileLen;
    // Exact multiple of blksize requires an extra 0-byte EOF DATA block
    this.totalBlocks = <u16>((fileLen / blksize) + 1);
    this.baseBlock = 1;
    this.nextSendBlock = 1;
    this.highestAcked = 0;
    this.lastAckSeen = 0;
    this.dupAcksSuppressed = 0;
    this.timeoutsTriggered = 0;
    this.retransmittedPkts = 0;
    this.packetsSent = 0;
    this.ticksSinceProgress = 0;
    this.retriesOnBase = 0;
    this.done = false;
    this.aborted = false;

    for (let i = 0; i < MAX_WINDOW; i++) {
      store<u8>(gTxSlotValidPtr + <usize>i, 0);
    }
  }

  fillSlot(block: u16): i32 {
    const slotIdx = <i32>((block - 1) % <u16>MAX_WINDOW);
    const startOff = (<i32>block - 1) * this.blksize;
    let chunk = this.fileLen - startOff;
    if (chunk < 0) chunk = 0;
    if (chunk > this.blksize) chunk = this.blksize;

    const dst = gTxWindowPtr + <usize>(slotIdx * SLOT_PAYLOAD_MAX);
    for (let i = 0; i < chunk; i++) {
      store<u8>(dst + <usize>i, load<u8>(gSrcFilePtr + <usize>(startOff + i)));
    }
    store<i32>(gTxSlotLensPtr + <usize>(slotIdx * 4), chunk);
    store<u16>(gTxSlotBlocksPtr + <usize>(slotIdx * 2), block);
    store<u8>(gTxSlotValidPtr + <usize>slotIdx, 1);
    return chunk;
  }

  // Emits next unsent packet in current window into gWireBufPtr, returning byte length or 0 if window full/EOF.
  emitNextWindowPacket(): i32 {
    if (this.done || this.aborted) return 0;
    const inFlight = <i32>(this.nextSendBlock - this.baseBlock);
    if (inFlight >= this.windowsize) return 0;
    if (this.nextSendBlock > this.totalBlocks) return 0;

    const blk = this.nextSendBlock;
    this.nextSendBlock++;
    const plen = this.fillSlot(blk);
    const slotIdx = <i32>((blk - 1) % <u16>MAX_WINDOW);
    const slotPtr = gTxWindowPtr + <usize>(slotIdx * SLOT_PAYLOAD_MAX);
    this.packetsSent++;
    return encodeData(gWireBufPtr, blk, slotPtr, plen);
  }

  // Handles incoming ACK with RFC 1123 Sorcerer's Apprentice duplicate-ACK suppression
  onAck(ackBlock: u16): void {
    if (this.done || this.aborted) return;

    if (ackBlock < this.baseBlock) {
      // Duplicate or stale ACK: suppress retransmission!
      this.dupAcksSuppressed++;
      return;
    }

    if (ackBlock >= this.nextSendBlock) {
      // Future ACK beyond sent window (ignore invalid)
      return;
    }

    // Cumulative ACK advances window base
    for (let b: u16 = this.baseBlock; b <= ackBlock; b++) {
      const slotIdx = <i32>((b - 1) % <u16>MAX_WINDOW);
      store<u8>(gTxSlotValidPtr + <usize>slotIdx, 0);
    }
    this.highestAcked = ackBlock;
    this.baseBlock = ackBlock + 1;
    this.ticksSinceProgress = 0;
    this.retriesOnBase = 0;

    if (ackBlock == this.totalBlocks) {
      this.done = true;
    }
  }

  // Advances 1 timer tick; if timeout expired, returns count of unacked window packets to retransmit
  onTick(): i32 {
    if (this.done || this.aborted) return 0;
    if (this.baseBlock >= this.nextSendBlock) return 0;

    this.ticksSinceProgress++;
    if (this.ticksSinceProgress >= this.timeoutTicks) {
      this.ticksSinceProgress = 0;
      this.timeoutsTriggered++;
      this.retriesOnBase++;
      if (this.retriesOnBase > 5) {
        this.aborted = true;
        return 0;
      }
      // Retransmit active unacknowledged window [baseBlock .. nextSendBlock - 1]
      const count = <i32>(this.nextSendBlock - this.baseBlock);
      this.retransmittedPkts += <u32>count;
      return count;
    }
    return 0;
  }

  encodeSlotForRetransmit(offsetFromBase: i32): i32 {
    const blk = this.baseBlock + <u16>offsetFromBase;
    const slotIdx = <i32>((blk - 1) % <u16>MAX_WINDOW);
    const plen = load<i32>(gTxSlotLensPtr + <usize>(slotIdx * 4));
    const slotPtr = gTxWindowPtr + <usize>(slotIdx * SLOT_PAYLOAD_MAX);
    this.packetsSent++;
    return encodeData(gWireBufPtr, blk, slotPtr, plen);
  }
}

export class TftpReceiverFsm {
  blksize: i32 = 512;
  windowsize: i32 = 4;
  expectedBlock: u16 = 1;
  windowCount: i32 = 0;
  bytesWritten: i32 = 0;
  eofReceived: bool = false;
  dupBlocksIgnored: u32 = 0;
  outOfOrderIgnored: u32 = 0;

  reset(blksize: i32, windowsize: i32): void {
    this.blksize = blksize;
    this.windowsize = windowsize;
    this.expectedBlock = 1;
    this.windowCount = 0;
    this.bytesWritten = 0;
    this.eofReceived = false;
    this.dupBlocksIgnored = 0;
    this.outOfOrderIgnored = 0;
  }

  // Returns ACK block number to send (>0) if ACK should be emitted, or 0 if buffering inside window
  onData(block: u16, payloadPtr: usize, payloadLen: i32): u16 {
    if (this.eofReceived) {
      this.dupBlocksIgnored++;
      return this.expectedBlock - 1;
    }
    if (block < this.expectedBlock) {
      this.dupBlocksIgnored++;
      // Re-ACK last contiguous block when sender timed out
      return this.expectedBlock - 1;
    }
    if (block > this.expectedBlock) {
      this.outOfOrderIgnored++;
      return this.expectedBlock - 1;
    }

    // In-order block
    for (let i = 0; i < payloadLen; i++) {
      if (this.bytesWritten + i < MAX_FILE_BYTES) {
        store<u8>(gDstFilePtr + <usize>(this.bytesWritten + i), load<u8>(payloadPtr + <usize>i));
      }
    }
    this.bytesWritten += payloadLen;
    this.expectedBlock++;
    this.windowCount++;

    if (payloadLen < this.blksize) {
      this.eofReceived = true;
      this.windowCount = 0;
      return block;
    }
    if (this.windowCount >= this.windowsize) {
      this.windowCount = 0;
      return block;
    }
    return 0;
  }
}
