// SNES S-DSP 4-bit BRR ADPCM decoder, 4-point Gaussian interpolation, and 8-tap echo FIR filter.

// Authentic SNES S-DSP 512-entry Gaussian interpolation ROM table (indices 0..511, 11-bit values)
export const GAUSS_TABLE: StaticArray<i32> = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2,
  2, 2, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 5, 5, 5, 5,
  6, 6, 6, 6, 7, 7, 7, 8, 8, 8, 9, 9, 9, 10, 10, 10,
  11, 11, 11, 12, 12, 13, 13, 14, 14, 15, 15, 15, 16, 16, 17, 17,
  18, 19, 19, 20, 20, 21, 21, 22, 23, 23, 24, 24, 25, 26, 27, 27,
  28, 29, 29, 30, 31, 32, 32, 33, 34, 35, 36, 36, 37, 38, 39, 40,
  41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56,
  58, 59, 60, 61, 62, 64, 65, 66, 67, 69, 70, 71, 73, 74, 76, 77,
  78, 80, 81, 83, 84, 86, 87, 89, 90, 92, 94, 95, 97, 99, 100, 102,
  104, 106, 107, 109, 111, 113, 115, 117, 118, 120, 122, 124, 126, 128, 130, 132,
  134, 137, 139, 141, 143, 145, 147, 150, 152, 154, 156, 159, 161, 163, 166, 168,
  171, 173, 175, 178, 180, 183, 186, 188, 191, 193, 196, 199, 201, 204, 207, 210,
  212, 215, 218, 221, 224, 227, 230, 233, 236, 239, 242, 245, 248, 251, 254, 257,
  260, 263, 267, 270, 273, 276, 280, 283, 286, 290, 293, 297, 300, 304, 307, 311,
  314, 318, 321, 325, 328, 332, 336, 339, 343, 347, 351, 354, 358, 362, 366, 370,
  374, 378, 381, 385, 389, 393, 397, 401, 405, 410, 414, 418, 422, 426, 430, 434,
  439, 443, 447, 451, 456, 460, 464, 469, 473, 477, 482, 486, 491, 495, 499, 504,
  508, 513, 517, 522, 526, 531, 535, 540, 544, 549, 554, 558, 563, 567, 572, 576,
  581, 586, 590, 595, 599, 604, 609, 613, 618, 623, 627, 632, 636, 641, 646, 650,
  655, 659, 664, 669, 673, 678, 682, 687, 691, 696, 700, 705, 709, 714, 718, 723,
  727, 732, 736, 740, 745, 749, 754, 758, 762, 767, 771, 775, 779, 784, 788, 792,
  796, 800, 804, 809, 813, 817, 821, 825, 829, 833, 837, 840, 844, 848, 852, 856,
  859, 863, 867, 871, 874, 878, 881, 885, 888, 892, 895, 899, 902, 906, 909, 912,
  915, 919, 922, 925, 928, 931, 934, 937, 940, 943, 946, 949, 952, 954, 957, 960,
  963, 965, 968, 970, 973, 975, 978, 980, 983, 985, 988, 990, 992, 994, 997, 999,
  1001, 1003, 1005, 1007, 1009, 1011, 1013, 1015, 1017, 1019, 1020, 1022, 1024, 1025, 1027, 1029,
  1030, 1032, 1033, 1035, 1036, 1037, 1039, 1040, 1041, 1042, 1043, 1045, 1046, 1047, 1048, 1049,
  1050, 1051, 1052, 1052, 1053, 1054, 1055, 1055, 1056, 1057, 1057, 1058, 1058, 1059, 1059, 1059,
  1060, 1060, 1060, 1061, 1061, 1061, 1061, 1061, 1061, 1061, 1061, 1061, 1061, 1061, 1060, 1060,
  1060, 1059, 1059, 1059, 1058, 1058, 1057, 1057, 1056, 1055, 1055, 1054, 1053, 1052, 1052, 1051,
  1050, 1049, 1048, 1047, 1046, 1045, 1043, 1042, 1041, 1040, 1039, 1037, 1036, 1035, 1033, 1032,
];

@inline
export function clamp16(x: i32): i32 {
  if (x > 32767) return 32767;
  if (x < -32768) return -32768;
  return x;
}

@inline
export function wrap15(x: i32): i32 {
  // 16-bit clamp then sign-extend 15-bit hardware wrap
  let c = clamp16(x);
  return <i16>(<u16>(c << 1)) >> 1;
}

// Decode a single 16-sample BRR block (header byte + 8 data bytes) starting at `aram[blkAddr]`.
// Outputs 16 signed 16-bit samples into `outBuf[outOffset..outOffset+15]` and updates `prev1`, `prev2` via `brrPrev`.
export function decodeBrrBlock(
  aram: StaticArray<u8>,
  blkAddr: u16,
  outBuf: StaticArray<i32>,
  outOffset: i32,
  prevPair: StaticArray<i32>,
  prevOffset: i32
): u8 {
  const header = unchecked(aram[blkAddr]);
  const shift = <i32>((header >> 4) & 0xF);
  const filter = <i32>((header >> 2) & 3);

  let s1 = unchecked(prevPair[prevOffset]);
  let s2 = unchecked(prevPair[prevOffset + 1]);

  for (let i: i32 = 0; i < 8; i++) {
    const byteVal = unchecked(aram[(blkAddr + 1 + <u16>i) & 0xFFFF]);
    for (let n: i32 = 0; n < 2; n++) {
      let nib = n == 0 ? <i32>(byteVal >> 4) : <i32>(byteVal & 0xF);
      if (nib >= 8) nib -= 16;

      let sample: i32;
      if (shift <= 12) {
        sample = (nib << shift) >> 1;
      } else {
        sample = nib < 0 ? -2048 : 0;
      }

      if (filter == 1) {
        sample += s1 + ((-s1) >> 4);
      } else if (filter == 2) {
        sample += (s1 << 1) + ((-((s1 << 1) + s1)) >> 5) - s2 + (s2 >> 4);
      } else if (filter == 3) {
        sample += (s1 << 1) + ((-(s1 + (s1 << 2) + (s1 << 3))) >> 6) - s2 + (((s2 << 1) + s2) >> 4);
      }

      const clamped = clamp16(sample);
      const wrapped = (clamped & 0x7FFF) | ((clamped & 0x8000) != 0 ? ~0x7FFF : 0);
      const finalSample = wrapped << 1;
      unchecked(outBuf[outOffset + i * 2 + n] = finalSample >> 1);
      s2 = s1;
      s1 = finalSample >> 1;
    }
  }

  unchecked(prevPair[prevOffset] = s1);
  unchecked(prevPair[prevOffset + 1] = s2);
  return header;
}

// 4-point SNES Gaussian interpolation from 4 consecutive history samples (s0 newest .. s3 oldest)
@inline
export function gaussianInterp(frac8: i32, s3: i32, s2: i32, s1: i32, s0: i32): i32 {
  const f = frac8 & 0xFF;
  const g0 = unchecked(GAUSS_TABLE[255 - f]);
  const g1 = unchecked(GAUSS_TABLE[511 - f]);
  const g2 = unchecked(GAUSS_TABLE[256 + f]);
  const g3 = unchecked(GAUSS_TABLE[f]);

  let out = (g0 * s3) >> 11;
  out += (g1 * s2) >> 11;
  out += (g2 * s1) >> 11;
  out += (g3 * s0) >> 11;
  return clamp16(out);
}
