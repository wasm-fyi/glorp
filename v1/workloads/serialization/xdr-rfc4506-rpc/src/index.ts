import "./abort";
import { XDR_BUF, MAX_XDR_BYTES, XdrStream } from "./xdr_stream";
import { encodeNfsTransaction, decodeAndVerifyNfsTransaction } from "./rpc_nfs";

const gStream = new XdrStream(XDR_BUF, MAX_XDR_BYTES);

@inline
function mix64(hIn: u64, v: u64): u64 {
  let h = hIn ^ v;
  h *= 1099511628211;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  return h ^ (h >> 33);
}

@inline
function hashWireBuffer(hIn: u64, ptr: usize, len: i32): u64 {
  let h = hIn;
  for (let i = 0; i < len; i++) {
    h ^= <u64>load<u8>(ptr + <usize>i);
    h *= 1099511628211;
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // Also test scalar/float/double XDR round-trip boundary alignment
  gStream.resetWrite();
  gStream.writeInt(-2147483648);
  gStream.writeHyper(-9000000000000000000);
  gStream.writeFloat(-123.625);
  gStream.writeDouble(3.141592653589793);
  gStream.writeString("A", 16);   // 1 byte + 3 zero pad bytes
  gStream.writeString("AB", 16);  // 2 bytes + 2 zero pad bytes
  gStream.writeString("ABC", 16); // 3 bytes + 1 zero pad byte
  gStream.writeString("ABCD", 16);// 4 bytes + 0 zero pad bytes
  const scalarLen = gStream.end;
  h = hashWireBuffer(h, XDR_BUF, scalarLen);

  gStream.resetRead(scalarLen);
  if (gStream.readInt() != -2147483648) return 0xDEAD0010;
  if (gStream.readHyper() != -9000000000000000000) return 0xDEAD0011;
  if (gStream.readFloat() != -123.625) return 0xDEAD0012;
  if (gStream.readDouble() != 3.141592653589793) return 0xDEAD0013;
  h = mix64(h, gStream.readStringHash(16));
  h = mix64(h, gStream.readStringHash(16));
  h = mix64(h, gStream.readStringHash(16));
  h = mix64(h, gStream.readStringHash(16));
  if (gStream.err || gStream.pos != scalarLen) return 0xDEAD0014;

  // Run 16 rounds of ONC-RPC v2 + NFSv3 Call/Reply XDR codec
  for (let round: u32 = 0; round < 16; round++) {
    for (let mode: i32 = 0; mode < 3; mode++) {
      const encTag = encodeNfsTransaction(gStream, round, mode);
      if (encTag == 0xDEAD0001) return 0xDEAD0020;
      const wireLen = gStream.end;
      h = hashWireBuffer(h, XDR_BUF, wireLen);
      const decTag = decodeAndVerifyNfsTransaction(gStream, wireLen, round, mode);
      if ((decTag >> 16) == 0xDEAD) return decTag;
      h = mix64(h, encTag);
      h = mix64(h, decTag);
      h = mix64(h, <u64>wireLen);
    }
  }

  return h;
}
