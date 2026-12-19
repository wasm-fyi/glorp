import "./abort";
import {
  OP_RRQ,
  OP_OACK,
  OP_DATA,
  OP_ACK,
  MAX_FILE_BYTES,
  gSrcFilePtr,
  gDstFilePtr,
  gWireBufPtr,
  encodeRequest,
  encodeOack,
  encodeAck,
  decodePacket,
  ParsedPacket,
  TftpOptions,
  TftpSenderFsm,
  TftpReceiverFsm,
} from "./tftp";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

const gParsed = new ParsedPacket();
const gSender = new TftpSenderFsm();
const gReceiver = new TftpReceiverFsm();
const gNegOpts = new TftpOptions();

function splitMix64(state: u64): u64 {
  // Pure helper using caller state via return
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
  return z ^ (z >>> 31);
}

function runKnownAnswerTests(): bool {
  // 1. RRQ + OACK option negotiation roundtrip (blksize=512, windowsize=4, timeout=2, tsize=1024)
  const reqLen = encodeRequest(gWireBufPtr, OP_RRQ, "firmware.bin", "octet", 512, 2, 1024, 4);
  if (!decodePacket(gWireBufPtr, reqLen, gParsed) || gParsed.opcode != OP_RRQ) return false;
  if (!gParsed.opts.hasBlksize || gParsed.opts.blksize != 512) return false;
  if (!gParsed.opts.hasWindowsize || gParsed.opts.windowsize != 4) return false;
  if (!gParsed.opts.hasTimeout || gParsed.opts.timeoutSec != 2) return false;
  if (!gParsed.opts.hasTsize || gParsed.opts.tsize != 1024) return false;

  gNegOpts.hasBlksize = true;
  gNegOpts.blksize = 512;
  gNegOpts.hasWindowsize = true;
  gNegOpts.windowsize = 4;
  gNegOpts.hasTimeout = true;
  gNegOpts.timeoutSec = 2;
  gNegOpts.hasTsize = true;
  gNegOpts.tsize = 1024;
  const oackLen = encodeOack(gWireBufPtr, gNegOpts);
  if (!decodePacket(gWireBufPtr, oackLen, gParsed) || gParsed.opcode != OP_OACK) return false;
  if (gParsed.opts.windowsize != 4 || gParsed.opts.blksize != 512) return false;

  // 2. Exact-multiple file size (1024 B with blksize=512 -> 3 blocks, block 3 is 0-byte EOF)
  //    plus duplicate-ACK suppression verification
  for (let i = 0; i < 1024; i++) {
    store<u8>(gSrcFilePtr + <usize>i, <u8>((i * 7 + 3) & 0xff));
  }
  gSender.reset(1024, 512, 2, 2);
  gReceiver.reset(512, 2);
  if (gSender.totalBlocks != 3) return false;

  // Send window 1: blocks 1 and 2
  const l1 = gSender.emitNextWindowPacket();
  if (!decodePacket(gWireBufPtr, l1, gParsed) || gParsed.block != 1 || gParsed.payloadLen != 512) return false;
  gReceiver.onData(gParsed.block, gParsed.payloadOffset, gParsed.payloadLen);

  const l2 = gSender.emitNextWindowPacket();
  if (!decodePacket(gWireBufPtr, l2, gParsed) || gParsed.block != 2 || gParsed.payloadLen != 512) return false;
  const ack1 = gReceiver.onData(gParsed.block, gParsed.payloadOffset, gParsed.payloadLen);
  if (ack1 != 2) return false;

  gSender.onAck(2);
  // Duplicate ACK(1) must be suppressed without retransmission
  gSender.onAck(1);
  if (gSender.dupAcksSuppressed != 1) return false;

  // Send block 3 (0-byte EOF)
  const l3 = gSender.emitNextWindowPacket();
  if (!decodePacket(gWireBufPtr, l3, gParsed) || gParsed.block != 3 || gParsed.payloadLen != 0) return false;
  const ack3 = gReceiver.onData(gParsed.block, gParsed.payloadOffset, gParsed.payloadLen);
  if (ack3 != 3 || !gReceiver.eofReceived || gReceiver.bytesWritten != 1024) return false;
  gSender.onAck(3);
  if (!gSender.done) return false;

  for (let i = 0; i < 1024; i++) {
    if (load<u8>(gDstFilePtr + <usize>i) != load<u8>(gSrcFilePtr + <usize>i)) return false;
  }

  return true;
}

export function benchmark(): u64 {
  if (!runKnownAnswerTests()) {
    return 0xDEAD0001;
  }

  let h: u64 = 14695981039346656037;
  let rng: u64 = 0x135023477440CAFE;

  const fileSizes: StaticArray<i32> = [2048, 4317, 8192, 12755, 6144, 9999];
  const blkSizes: StaticArray<i32> = [512, 256, 512, 512, 256, 512];
  const winSizes: StaticArray<i32> = [4, 8, 16, 4, 8, 1];

  for (let caseIdx = 0; caseIdx < 6; caseIdx++) {
    const fsize = unchecked(fileSizes[caseIdx]);
    const blk = unchecked(blkSizes[caseIdx]);
    const win = unchecked(winSizes[caseIdx]);

    for (let i = 0; i < fsize && i < MAX_FILE_BYTES; i++) {
      rng = splitMix64(rng);
      store<u8>(gSrcFilePtr + <usize>i, <u8>(rng & 0xff));
    }

    // Negotiate RRQ + OACK
    const reqLen = encodeRequest(gWireBufPtr, OP_RRQ, "image.rom", "octet", blk, 2, <u32>fsize, win);
    decodePacket(gWireBufPtr, reqLen, gParsed);
    h = mix64(h, <u64>gParsed.opts.blksize);
    h = mix64(h, <u64>gParsed.opts.windowsize);

    const oackLen = encodeOack(gWireBufPtr, gParsed.opts);
    decodePacket(gWireBufPtr, oackLen, gParsed);

    gSender.reset(fsize, gParsed.opts.blksize, gParsed.opts.windowsize, gParsed.opts.timeoutSec);
    gReceiver.reset(gParsed.opts.blksize, gParsed.opts.windowsize);

    let step = 0;
    while (!gSender.done && !gSender.aborted && step < 400) {
      step++;
      let ackToSend: u16 = 0;

      // Emit full window burst
      while (true) {
        const wlen = gSender.emitNextWindowPacket();
        if (wlen == 0) break;

        for (let b = 0; b < wlen; b++) {
          h = mix64(h, <u64>load<u8>(gWireBufPtr + <usize>b));
        }

        // Deterministic packet loss (~10%)
        rng = splitMix64(rng);
        if ((rng % 10) == 0) {
          continue;
        }

        if (decodePacket(gWireBufPtr, wlen, gParsed) && gParsed.opcode == OP_DATA) {
          const ackBlk = gReceiver.onData(gParsed.block, gParsed.payloadOffset, gParsed.payloadLen);
          if (ackBlk > 0) {
            ackToSend = ackBlk;
          }
        }
      }

      if (ackToSend > 0) {
        const ackLen = encodeAck(gWireBufPtr, ackToSend);
        if (decodePacket(gWireBufPtr, ackLen, gParsed) && gParsed.opcode == OP_ACK) {
          gSender.onAck(gParsed.block);
          // Inject occasional duplicate ACK to exercise Sorcerer's Apprentice suppression
          if ((step % 5) == 0 && gParsed.block > 1) {
            gSender.onAck(gParsed.block - 1);
          }
        }
      }

      // Advance timer and handle window retransmission on timeout
      const retxCount = gSender.onTick();
      if (retxCount > 0) {
        let rAck: u16 = 0;
        for (let r = 0; r < retxCount; r++) {
          const rlen = gSender.encodeSlotForRetransmit(r);
          if (decodePacket(gWireBufPtr, rlen, gParsed) && gParsed.opcode == OP_DATA) {
            const ab = gReceiver.onData(gParsed.block, gParsed.payloadOffset, gParsed.payloadLen);
            if (ab > 0) rAck = ab;
          }
        }
        if (rAck > 0) {
          gSender.onAck(rAck);
        }
      }
    }

    if (!gSender.done || gReceiver.bytesWritten != fsize) {
      return 0xDEAD0010 + <u64>caseIdx;
    }

    for (let i = 0; i < fsize; i++) {
      const b = load<u8>(gDstFilePtr + <usize>i);
      if (b != load<u8>(gSrcFilePtr + <usize>i)) {
        return 0xDEAD0020 + <u64>caseIdx;
      }
      h = mix64(h, <u64>b);
    }

    h = mix64(h, <u64>gSender.packetsSent);
    h = mix64(h, <u64>gSender.retransmittedPkts);
    h = mix64(h, <u64>gSender.dupAcksSuppressed);
    h = mix64(h, <u64>gSender.timeoutsTriggered);
    h = mix64(h, <u64>gReceiver.dupBlocksIgnored);
    h = mix64(h, <u64>gReceiver.outOfOrderIgnored);
  }

  return h;
}
