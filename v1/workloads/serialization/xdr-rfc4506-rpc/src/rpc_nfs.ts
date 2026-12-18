import { XdrStream, SCRATCH_BUF } from "./xdr_stream";

// ONC-RPC v2 & NFSv3 constants
export const RPC_CALL: u32 = 0;
export const RPC_REPLY: u32 = 1;
export const RPC_VERS: u32 = 2;
export const NFS_PROG: u32 = 100003;
export const NFS_V3: u32 = 3;

export const PROC_LOOKUP: u32 = 3;
export const PROC_WRITE: u32 = 7;
export const PROC_READDIRPLUS: u32 = 17;

export const AUTH_NONE: u32 = 0;
export const AUTH_SYS: u32 = 1;

export const MSG_ACCEPTED: u32 = 0;
export const MSG_DENIED: u32 = 1;
export const ACCEPT_SUCCESS: u32 = 0;
export const NFS3_OK: u32 = 0;
export const NFS3ERR_NOENT: u32 = 2;

export const FH_BUF: usize = memory.data(64);
export const PAYLOAD_BUF: usize = memory.data(512);
export const VERF_BUF: usize = memory.data(16);

function fillBytes(ptr: usize, len: i32, seed: u32): void {
  for (let i = 0; i < len; i++) {
    store<u8>(ptr + <usize>i, <u8>(((i * 37 + <i32>seed * 19 + 11) ^ (i >> 2)) & 0xff));
  }
}

function hashBytes(ptr: usize, len: i32): u64 {
  let h: u64 = 14695981039346656037;
  for (let i = 0; i < len; i++) {
    h ^= <u64>load<u8>(ptr + <usize>i);
    h *= 1099511628211;
  }
  return h;
}

function writeOpaqueAuthSys(x: XdrStream, stamp: u32, host: string, uid: u32, gid: u32, auxCount: i32): void {
  x.writeUint(AUTH_SYS);
  // Compute exact auth_sys body length (aligned to 4 bytes)
  const nameLen = host.length;
  const namePadded = (nameLen + 3) & ~3;
  const bodyLen = 4 + 4 + namePadded + 4 + 4 + 4 + auxCount * 4;
  x.writeUint(<u32>bodyLen);
  const startPos = x.pos;
  x.writeUint(stamp);
  x.writeString(host, 255);
  x.writeUint(uid);
  x.writeUint(gid);
  x.writeUint(<u32>auxCount);
  for (let i = 0; i < auxCount; i++) {
    x.writeUint(1000 + <u32>i * 10);
  }
  if (x.pos - startPos != bodyLen) {
    x.err = true;
  }
}

function writeAuthNone(x: XdrStream): void {
  x.writeUint(AUTH_NONE);
  x.writeUint(0);
}

function writeFattr3(x: XdrStream, fileId: u64, size: u64, mode: u32, seed: u32): void {
  x.writeUint(1); // NF3REG
  x.writeUint(mode);
  x.writeUint(1); // nlink
  x.writeUint(1000); // uid
  x.writeUint(100); // gid
  x.writeUhyper(size);
  x.writeUhyper((size + 4095) & ~<u64>4095); // used
  x.writeUint(0); x.writeUint(0); // specdata3
  x.writeUhyper(0x0001_0000_0000_0001 + <u64>seed); // fsid
  x.writeUhyper(fileId);
  x.writeUint(1766000000 + seed); x.writeUint(123456); // atime
  x.writeUint(1766000100 + seed); x.writeUint(654321); // mtime
  x.writeUint(1766000200 + seed); x.writeUint(999999); // ctime
}

export function encodeNfsTransaction(x: XdrStream, round: u32, mode: i32): u64 {
  x.resetWrite();
  const xid: u32 = 0x5000_1000 + round * 13 + <u32>mode;

  // --- 1. Encode ONC-RPC Call ---
  x.writeUint(xid);
  x.writeUint(RPC_CALL);
  x.writeUint(RPC_VERS);
  x.writeUint(NFS_PROG);
  x.writeUint(NFS_V3);

  let procNum: u32 = PROC_LOOKUP;
  if (mode == 1) procNum = PROC_WRITE;
  else if (mode == 2) procNum = PROC_READDIRPLUS;
  x.writeUint(procNum);

  writeOpaqueAuthSys(x, 1766000000 + round, "node-worker-07.dc1", 1001, 100, 3);
  writeAuthNone(x);

  // Odd-sized filehandle (29 bytes -> 3 bytes zero padding)
  const fhLen: i32 = 29;
  fillBytes(FH_BUF, fhLen, round + 1);
  x.writeVarOpaque(FH_BUF, fhLen, 64);

  let expectedHash: u64 = 14695981039346656037;
  if (mode == 0) {
    // LOOKUP3args
    x.writeString("manifest_v3.bin", 255);
  } else if (mode == 1) {
    // WRITE3args with non-multiple-of-4 opaque payload
    const writeLen: i32 = 41 + <i32>(round & 7);
    fillBytes(PAYLOAD_BUF, writeLen, round + 77);
    x.writeUhyper(4096 + <u64>round * 512);
    x.writeUint(<u32>writeLen);
    x.writeUint(2); // FILE_SYNC
    x.writeVarOpaque(PAYLOAD_BUF, writeLen, 512);
    expectedHash ^= hashBytes(PAYLOAD_BUF, writeLen);
  } else {
    // READDIRPLUS3args
    fillBytes(VERF_BUF, 8, round + 33);
    x.writeUhyper(<u64>round * 64);
    x.writeFixedOpaque(VERF_BUF, 8);
    x.writeUint(4096);
    x.writeUint(16384);
  }

  // --- 2. Append paired ONC-RPC Reply in same XDR stream ---
  x.writeUint(xid);
  x.writeUint(RPC_REPLY);
  x.writeUint(MSG_ACCEPTED);
  writeAuthNone(x);
  x.writeUint(ACCEPT_SUCCESS);

  if (mode == 0) {
    // LOOKUP3res (discriminated union: OK on even rounds, NOENT on odd rounds)
    const ok = (round & 1) == 0;
    x.writeUint(ok ? NFS3_OK : NFS3ERR_NOENT);
    if (ok) {
      fillBytes(FH_BUF, 31, round + 99);
      x.writeVarOpaque(FH_BUF, 31, 64);
      x.writeBool(true); // post_op_attr present
      writeFattr3(x, 9001 + <u64>round, 65539, 0o644, round);
      x.writeBool(true); // dir_attributes present
      writeFattr3(x, 2, 4096, 0o755, round);
    } else {
      x.writeBool(false); // dir_attributes absent
    }
  } else if (mode == 1) {
    // WRITE3res
    x.writeUint(NFS3_OK);
    x.writeBool(false); // wcc pre_op_attr
    x.writeBool(true);  // wcc post_op_attr
    writeFattr3(x, 555 + <u64>round, 8192, 0o600, round);
    x.writeUint(41 + (round & 7));
    x.writeUint(2); // FILE_SYNC
    fillBytes(VERF_BUF, 8, round + 55);
    x.writeFixedOpaque(VERF_BUF, 8);
  } else {
    // READDIRPLUS3res with linked-list option<entryplus3> chain
    x.writeUint(NFS3_OK);
    x.writeBool(true);
    writeFattr3(x, 2, 8192, 0o755, round);
    fillBytes(VERF_BUF, 8, round + 44);
    x.writeFixedOpaque(VERF_BUF, 8);
    // 4 linked entries
    for (let e = 0; e < 4; e++) {
      x.writeBool(true); // value_follows = TRUE
      x.writeUhyper(1000 + <u64>e + <u64>round * 10);
      x.writeString(e == 0 ? "a.c" : (e == 1 ? "config.toml" : (e == 2 ? "lib" : "z")), 255);
      x.writeUhyper(<u64>(e + 1) * 128);
      x.writeBool(true);
      writeFattr3(x, 1000 + <u64>e, 512 * <u64>(e + 1), 0o644, round);
      x.writeBool(e != 2); // post_op_fh3 present for files, absent for entry 2
      if (e != 2) {
        fillBytes(FH_BUF, 19 + e, round + <u32>e);
        x.writeVarOpaque(FH_BUF, 19 + e, 64);
      }
    }
    x.writeBool(false); // end of linked list
    x.writeBool(true);  // eof
  }

  // Every XDR message must end on a 4-byte word boundary
  if ((x.end & 3) != 0 || x.err) {
    return 0xDEAD0001;
  }
  return expectedHash;
}

function skipAuth(x: XdrStream): u64 {
  const flavor = x.readUint();
  const len = <i32>x.readUint();
  if (len < 0 || len > 400) {
    x.err = true;
    return 0;
  }
  x.readFixedOpaque(SCRATCH_BUF, len);
  return <u64>flavor ^ (<u64>len << 16) ^ hashBytes(SCRATCH_BUF, len);
}

function skipFattr3(x: XdrStream): u64 {
  let h: u64 = 14695981039346656037;
  const ftype = x.readUint();
  const mode = x.readUint();
  const nlink = x.readUint();
  const uid = x.readUint();
  const gid = x.readUint();
  const size = x.readUhyper();
  const used = x.readUhyper();
  const rdev0 = x.readUint();
  const rdev1 = x.readUint();
  const fsid = x.readUhyper();
  const fileid = x.readUhyper();
  for (let i = 0; i < 6; i++) {
    h ^= <u64>x.readUint();
    h *= 1099511628211;
  }
  return h ^ fsid ^ fileid ^ size ^ used ^ <u64>(ftype + mode + nlink + uid + gid + rdev0 + rdev1);
}

export function decodeAndVerifyNfsTransaction(x: XdrStream, totalLen: i32, round: u32, mode: i32): u64 {
  x.resetRead(totalLen);
  let digest: u64 = 14695981039346656037;

  // 1. Decode Call
  const callXid = x.readUint();
  const callDir = x.readUint();
  const rpcvers = x.readUint();
  const prog = x.readUint();
  const vers = x.readUint();
  const proc = x.readUint();
  if (callDir != RPC_CALL || rpcvers != RPC_VERS || prog != NFS_PROG || vers != NFS_V3) {
    return 0xDEAD0002;
  }
  digest ^= skipAuth(x);
  digest ^= skipAuth(x);
  const fhLen = x.readVarOpaque(SCRATCH_BUF, 64);
  digest ^= hashBytes(SCRATCH_BUF, fhLen);

  if (proc == PROC_LOOKUP) {
    digest ^= x.readStringHash(255);
  } else if (proc == PROC_WRITE) {
    const off = x.readUhyper();
    const cnt = x.readUint();
    const stable = x.readUint();
    const wlen = x.readVarOpaque(SCRATCH_BUF, 512);
    if (<u32>wlen != cnt) return 0xDEAD0003;
    digest ^= off ^ <u64>stable ^ hashBytes(SCRATCH_BUF, wlen);
  } else if (proc == PROC_READDIRPLUS) {
    const cookie = x.readUhyper();
    x.readFixedOpaque(SCRATCH_BUF, 8);
    const dircnt = x.readUint();
    const maxcnt = x.readUint();
    digest ^= cookie ^ hashBytes(SCRATCH_BUF, 8) ^ <u64>(dircnt + maxcnt);
  } else {
    return 0xDEAD0004;
  }

  // 2. Decode Reply
  const repXid = x.readUint();
  const repDir = x.readUint();
  const repStat = x.readUint();
  if (repXid != callXid || repDir != RPC_REPLY || repStat != MSG_ACCEPTED) {
    return 0xDEAD0005;
  }
  digest ^= skipAuth(x);
  const acceptStat = x.readUint();
  if (acceptStat != ACCEPT_SUCCESS) return 0xDEAD0006;

  const nfsStat = x.readUint();
  if (mode == 0) {
    if (nfsStat == NFS3_OK) {
      const rfh = x.readVarOpaque(SCRATCH_BUF, 64);
      digest ^= hashBytes(SCRATCH_BUF, rfh);
      if (x.readBool()) digest ^= skipFattr3(x);
      if (x.readBool()) digest ^= skipFattr3(x);
    } else {
      if (x.readBool()) digest ^= skipFattr3(x);
    }
  } else if (mode == 1) {
    if (nfsStat != NFS3_OK) return 0xDEAD0007;
    if (x.readBool()) { x.readUhyper(); x.readUhyper(); x.readUhyper(); }
    if (x.readBool()) digest ^= skipFattr3(x);
    const committed = x.readUint();
    const how = x.readUint();
    x.readFixedOpaque(SCRATCH_BUF, 8);
    digest ^= <u64>committed ^ <u64>how ^ hashBytes(SCRATCH_BUF, 8);
  } else {
    if (nfsStat != NFS3_OK) return 0xDEAD0008;
    if (x.readBool()) digest ^= skipFattr3(x);
    x.readFixedOpaque(SCRATCH_BUF, 8);
    digest ^= hashBytes(SCRATCH_BUF, 8);
    while (x.readBool()) {
      const fid = x.readUhyper();
      const nh = x.readStringHash(255);
      const ck = x.readUhyper();
      digest ^= fid ^ nh ^ ck;
      if (x.readBool()) digest ^= skipFattr3(x);
      if (x.readBool()) {
        const efh = x.readVarOpaque(SCRATCH_BUF, 64);
        digest ^= hashBytes(SCRATCH_BUF, efh);
      }
    }
    const eof = x.readBool();
    digest ^= eof ? 1 : 0;
  }

  if (x.err || x.pos != totalLen) {
    return 0xDEAD0009;
  }
  return digest ^ <u64>round;
}
