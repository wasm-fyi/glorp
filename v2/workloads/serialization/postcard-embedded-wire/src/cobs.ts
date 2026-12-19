// Consistent Overhead Byte Stuffing (COBS) encoder & decoder with 0x00 packet delimiter

export function cobsEncode(src: usize, srcLen: i32, dst: usize, dstCap: i32): i32 {
  if (dstCap < srcLen + 2) return -1;

  let codeIdx: i32 = 0;
  let writeIdx: i32 = 1;
  let code: u8 = 1;

  for (let i = 0; i < srcLen; i++) {
    const b = load<u8>(src + <usize>i);
    if (b == 0) {
      store<u8>(dst + <usize>codeIdx, code);
      codeIdx = writeIdx;
      writeIdx++;
      if (writeIdx > dstCap) return -1;
      code = 1;
    } else {
      if (writeIdx >= dstCap) return -1;
      store<u8>(dst + <usize>writeIdx, b);
      writeIdx++;
      code++;
      if (code == 0xFF) {
        store<u8>(dst + <usize>codeIdx, code);
        codeIdx = writeIdx;
        writeIdx++;
        if (writeIdx > dstCap) return -1;
        code = 1;
      }
    }
  }

  // Per COBS spec: if we ended right after emitting a 0xFF block AND more bytes follow? No,
  // wait: if src ended right after 254 non-zero bytes, code == 1 and codeIdx == writeIdx - 1;
  // standard COBS omits the trailing phantom header byte ONLY if codeIdx was opened solely for
  // a 0xFF rollover at the exact end of input! Let's check:
  // If srcLen == 254 non-zero bytes: writeIdx = 255, codeIdx = 255, writeIdx = 256 -> omit trailing 1!
  // Wait: if srcLen == 254 non-zero, loop ends with codeIdx=255, writeIdx=256, code=1.
  // Standard COBS encodes 254 non-zero bytes into 255 bytes (not 256), while [] -> [0x01].
  if (srcLen > 0 && code == 1 && codeIdx == writeIdx - 1 && load<u8>(src + <usize>(srcLen - 1)) != 0) {
    return codeIdx;
  }

  store<u8>(dst + <usize>codeIdx, code);
  return writeIdx;
}

export function cobsDecode(src: usize, srcLen: i32, dst: usize, dstCap: i32): i32 {
  if (srcLen <= 0) return -1;

  let readIdx: i32 = 0;
  let writeIdx: i32 = 0;

  while (readIdx < srcLen) {
    const code = load<u8>(src + <usize>readIdx);
    readIdx++;
    if (code == 0) return -1; // Unexpected zero delimiter inside COBS frame

    const copyCount = <i32>code - 1;
    if (readIdx + copyCount > srcLen) return -1; // Truncated block
    if (writeIdx + copyCount > dstCap) return -1;

    for (let i = 0; i < copyCount; i++) {
      const b = load<u8>(src + <usize>(readIdx + i));
      if (b == 0) return -1; // Zero byte inside data run is invalid COBS
      store<u8>(dst + <usize>(writeIdx + i), b);
    }
    readIdx += copyCount;
    writeIdx += copyCount;

    if (code < 0xFF && readIdx < srcLen) {
      if (writeIdx >= dstCap) return -1;
      store<u8>(dst + <usize>writeIdx, 0);
      writeIdx++;
    }
  }

  return writeIdx;
}

// CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF)
export function crc16Ccitt(ptr: usize, len: i32): u16 {
  let crc: u32 = 0xFFFF;
  for (let i = 0; i < len; i++) {
    crc ^= (<u32>load<u8>(ptr + <usize>i)) << 8;
    for (let b = 0; b < 8; b++) {
      if ((crc & 0x8000) != 0) {
        crc = ((crc << 1) ^ 0x1021) & 0xFFFF;
      } else {
        crc = (crc << 1) & 0xFFFF;
      }
    }
  }
  return <u16>crc;
}
