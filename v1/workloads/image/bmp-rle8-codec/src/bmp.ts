export const BI_RGB: u32 = 0;
export const BI_RLE8: u32 = 1;

@inline
export function writeU16LE(ptr: usize, off: usize, v: u32): void {
  store<u8>(ptr + off, v & 0xff);
  store<u8>(ptr + off + 1, (v >> 8) & 0xff);
}

@inline
export function writeU32LE(ptr: usize, off: usize, v: u32): void {
  store<u8>(ptr + off, v & 0xff);
  store<u8>(ptr + off + 1, (v >> 8) & 0xff);
  store<u8>(ptr + off + 2, (v >> 16) & 0xff);
  store<u8>(ptr + off + 3, (v >> 24) & 0xff);
}

@inline
export function readU16LE(ptr: usize, off: usize): u32 {
  return (
    (<u32>load<u8>(ptr + off)) |
    ((<u32>load<u8>(ptr + off + 1)) << 8)
  );
}

@inline
export function readU32LE(ptr: usize, off: usize): u32 {
  return (
    (<u32>load<u8>(ptr + off)) |
    ((<u32>load<u8>(ptr + off + 1)) << 8) |
    ((<u32>load<u8>(ptr + off + 2)) << 16) |
    ((<u32>load<u8>(ptr + off + 3)) << 24)
  );
}

export function writeDibHeaders(
  outPtr: usize,
  w: i32,
  h: i32,
  bpp: u32,
  compression: u32,
  imageSize: u32,
  clrUsed: u32
): usize {
  const paletteBytes = clrUsed * 4;
  const offBits: u32 = 54 + paletteBytes;
  const fileSize: u32 = offBits + imageSize;

  // BITMAPFILEHEADER (14 bytes)
  store<u8>(outPtr + 0, 0x42); // 'B'
  store<u8>(outPtr + 1, 0x4d); // 'M'
  writeU32LE(outPtr, 2, fileSize);
  writeU32LE(outPtr, 6, 0);
  writeU32LE(outPtr, 10, offBits);

  // BITMAPINFOHEADER (40 bytes)
  writeU32LE(outPtr, 14, 40);
  writeU32LE(outPtr, 18, <u32>w);
  writeU32LE(outPtr, 22, <u32>h);
  writeU16LE(outPtr, 26, 1);
  writeU16LE(outPtr, 28, bpp);
  writeU32LE(outPtr, 30, compression);
  writeU32LE(outPtr, 34, imageSize);
  writeU32LE(outPtr, 38, 2835);
  writeU32LE(outPtr, 42, 2835);
  writeU32LE(outPtr, 46, clrUsed);
  writeU32LE(outPtr, 50, 0);

  return 54;
}

export function encodeBmpRle8(
  idxPtr: usize,
  palettePtr: usize,
  w: i32,
  h: i32,
  outPtr: usize
): u32 {
  const hdrEnd = writeDibHeaders(outPtr, w, h, 8, BI_RLE8, 0, 256);

  // Write 256-entry RGBQUAD palette
  for (let i: usize = 0; i < 1024; i++) {
    store<u8>(outPtr + hdrEnd + i, load<u8>(palettePtr + i));
  }

  let pos: usize = hdrEnd + 1024;
  const dataStart = pos;

  // Bottom-up scanline encoding with delta escapes (0x00 0x02 dx dy),
  // encoded runs (cnt, val), and word-aligned absolute runs (0x00 N bytes...)
  for (let row: i32 = 0; row < h; row++) {
    const srcRow = h - 1 - row;
    const rowPtr = idxPtr + <usize>(srcRow * w);
    let x: i32 = 0;

    // Trim trailing zeros when sparse to exercise delta/EOL escapes
    let rowEnd: i32 = w;
    while (rowEnd > 0 && load<u8>(rowPtr + <usize>(rowEnd - 1)) == 0) {
      rowEnd--;
    }

    while (x < rowEnd) {
      const c = load<u8>(rowPtr + <usize>x);

      // Count repeating run
      let runLen: i32 = 1;
      while (x + runLen < rowEnd && runLen < 255 && load<u8>(rowPtr + <usize>(x + runLen)) == c) {
        runLen++;
      }

      // Use RLE8 delta escape for long background (0) gaps inside sparse sprites
      if (c == 0 && runLen >= 4 && x + runLen < rowEnd) {
        store<u8>(outPtr + pos, 0x00);
        store<u8>(outPtr + pos + 1, 0x02);
        store<u8>(outPtr + pos + 2, <u8>runLen);
        store<u8>(outPtr + pos + 3, 0);
        pos += 4;
        x += runLen;
        continue;
      }

      if (runLen >= 2) {
        store<u8>(outPtr + pos, <u8>runLen);
        store<u8>(outPtr + pos + 1, c);
        pos += 2;
        x += runLen;
        continue;
      }

      // Count non-repeating literal run for absolute mode (N >= 3)
      let absLen: i32 = 0;
      while (x + absLen < rowEnd && absLen < 255) {
        const cur = load<u8>(rowPtr + <usize>(x + absLen));
        if (
          x + absLen + 2 < rowEnd &&
          load<u8>(rowPtr + <usize>(x + absLen + 1)) == cur &&
          load<u8>(rowPtr + <usize>(x + absLen + 2)) == cur
        ) {
          break;
        }
        absLen++;
      }

      if (absLen >= 3) {
        store<u8>(outPtr + pos, 0x00);
        store<u8>(outPtr + pos + 1, <u8>absLen);
        pos += 2;
        for (let k: i32 = 0; k < absLen; k++) {
          store<u8>(outPtr + pos, load<u8>(rowPtr + <usize>(x + k)));
          pos++;
        }
        if ((absLen & 1) != 0) {
          store<u8>(outPtr + pos, 0);
          pos++;
        }
        x += absLen;
      } else {
        // 1 or 2 literals -> encoded run of length 1
        store<u8>(outPtr + pos, 1);
        store<u8>(outPtr + pos + 1, c);
        pos += 2;
        x += 1;
      }
    }

    if (row + 1 < h) {
      store<u8>(outPtr + pos, 0x00);
      store<u8>(outPtr + pos + 1, 0x00); // End of Line
      pos += 2;
    }
  }

  store<u8>(outPtr + pos, 0x00);
  store<u8>(outPtr + pos + 1, 0x01); // End of Bitmap
  pos += 2;

  const totalSize = <u32>pos;
  const imgSize = <u32>(pos - dataStart);
  writeU32LE(outPtr, 2, totalSize);
  writeU32LE(outPtr, 34, imgSize);
  return totalSize;
}

export function decodeBmpRle8(
  bmpPtr: usize,
  bmpLen: u32,
  outIdxPtr: usize,
  outPalettePtr: usize,
  expectedW: i32,
  expectedH: i32
): i32 {
  if (bmpLen < 54) return -1;
  if (load<u8>(bmpPtr) != 0x42 || load<u8>(bmpPtr + 1) != 0x4d) return -2;

  const offBits = readU32LE(bmpPtr, 10);
  const w = <i32>readU32LE(bmpPtr, 18);
  const h = <i32>readU32LE(bmpPtr, 22);
  const bpp = readU16LE(bmpPtr, 28);
  const comp = readU32LE(bmpPtr, 30);
  if (w != expectedW || h != expectedH || bpp != 8 || comp != BI_RLE8) return -3;

  // Copy 256-entry RGBQUAD palette
  for (let i: usize = 0; i < 1024; i++) {
    store<u8>(outPalettePtr + i, load<u8>(bmpPtr + 54 + i));
  }

  // Zero-clear destination pixel buffer (required for delta escapes & short lines)
  const totalPixels: usize = <usize>(w * h);
  for (let i: usize = 0; i < totalPixels; i++) {
    store<u8>(outIdxPtr + i, 0);
  }

  let pos: usize = <usize>offBits;
  const endPos: usize = <usize>bmpLen;
  let x: i32 = 0;
  let row: i32 = 0;

  while (pos + 1 < endPos) {
    const b0 = <i32>load<u8>(bmpPtr + pos);
    const b1 = <i32>load<u8>(bmpPtr + pos + 1);
    pos += 2;

    if (b0 > 0) {
      // Encoded run
      if (row >= 0 && row < h) {
        const dstRow = h - 1 - row;
        const base = outIdxPtr + <usize>(dstRow * w);
        for (let k: i32 = 0; k < b0; k++) {
          if (x < w) {
            store<u8>(base + <usize>x, <u8>b1);
          }
          x++;
        }
      }
    } else if (b1 == 0) {
      // End of Line
      x = 0;
      row++;
    } else if (b1 == 1) {
      // End of Bitmap
      break;
    } else if (b1 == 2) {
      // Delta escape
      if (pos + 1 >= endPos) break;
      const dx = <i32>load<u8>(bmpPtr + pos);
      const dy = <i32>load<u8>(bmpPtr + pos + 1);
      pos += 2;
      x += dx;
      row += dy;
    } else {
      // Absolute mode run of b1 bytes, word-aligned
      const dstRow = h - 1 - row;
      const base = outIdxPtr + <usize>(dstRow * w);
      for (let k: i32 = 0; k < b1; k++) {
        if (pos >= endPos) break;
        const px = load<u8>(bmpPtr + pos);
        pos++;
        if (row >= 0 && row < h && x < w) {
          store<u8>(base + <usize>x, px);
        }
        x++;
      }
      if ((b1 & 1) != 0 && pos < endPos) {
        pos++;
      }
    }
  }
  return 0;
}

export function encodeBmpDibRgb(
  rgbaPtr: usize,
  w: i32,
  h: i32,
  bpp: u32,
  outPtr: usize
): u32 {
  const bytesPerPx: i32 = <i32>(bpp >> 3);
  const rawStride: i32 = w * bytesPerPx;
  const paddedStride: i32 = (rawStride + 3) & ~3;
  const imgSize: u32 = <u32>(paddedStride * h);

  const hdrEnd = writeDibHeaders(outPtr, w, h, bpp, BI_RGB, imgSize, 0);
  for (let row: i32 = 0; row < h; row++) {
    const srcRow = h - 1 - row;
    const sBase = rgbaPtr + <usize>(srcRow * w * 4);
    const dBase = outPtr + hdrEnd + <usize>(row * paddedStride);

    for (let x: i32 = 0; x < w; x++) {
      const sp = sBase + <usize>(x * 4);
      const dp = dBase + <usize>(x * bytesPerPx);
      store<u8>(dp + 0, load<u8>(sp + 2)); // B
      store<u8>(dp + 1, load<u8>(sp + 1)); // G
      store<u8>(dp + 2, load<u8>(sp + 0)); // R
      if (bytesPerPx == 4) {
        store<u8>(dp + 3, load<u8>(sp + 3)); // A
      }
    }
    for (let p: i32 = rawStride; p < paddedStride; p++) {
      store<u8>(dBase + <usize>p, 0);
    }
  }
  return <u32>hdrEnd + imgSize;
}

export function decodeBmpDibRgb(
  bmpPtr: usize,
  outRgbaPtr: usize,
  expectedW: i32,
  expectedH: i32,
  expectedBpp: u32
): i32 {
  const offBits = <usize>readU32LE(bmpPtr, 10);
  const w = <i32>readU32LE(bmpPtr, 18);
  const h = <i32>readU32LE(bmpPtr, 22);
  const bpp = readU16LE(bmpPtr, 28);
  const comp = readU32LE(bmpPtr, 30);
  if (w != expectedW || h != expectedH || bpp != expectedBpp || comp != BI_RGB) return -1;

  const bytesPerPx: i32 = <i32>(bpp >> 3);
  const paddedStride: i32 = ((w * bytesPerPx) + 3) & ~3;

  for (let row: i32 = 0; row < h; row++) {
    const dstRow = h - 1 - row;
    const sBase = bmpPtr + offBits + <usize>(row * paddedStride);
    const dBase = outRgbaPtr + <usize>(dstRow * w * 4);
    for (let x: i32 = 0; x < w; x++) {
      const sp = sBase + <usize>(x * bytesPerPx);
      const dp = dBase + <usize>(x * 4);
      store<u8>(dp + 0, load<u8>(sp + 2)); // R
      store<u8>(dp + 1, load<u8>(sp + 1)); // G
      store<u8>(dp + 2, load<u8>(sp + 0)); // B
      store<u8>(dp + 3, bytesPerPx == 4 ? load<u8>(sp + 3) : 255);
    }
  }
  return 0;
}
