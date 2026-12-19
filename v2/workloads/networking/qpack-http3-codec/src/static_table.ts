import { hashBytes, simdBytesEqual } from "./prefix_int";

export const STATIC_TABLE_COUNT: i32 = 99;
const ARENA_CAP: i32 = 4096;

const STATIC_ARENA: usize = memory.data(ARENA_CAP);
const STATIC_NAME_OFF: usize = memory.data(STATIC_TABLE_COUNT * 2);
const STATIC_NAME_LEN: usize = memory.data(STATIC_TABLE_COUNT);
const STATIC_VAL_OFF: usize = memory.data(STATIC_TABLE_COUNT * 2);
const STATIC_VAL_LEN: usize = memory.data(STATIC_TABLE_COUNT);
const STATIC_NAME_HASH: usize = memory.data(STATIC_TABLE_COUNT * 4);
const STATIC_VAL_HASH: usize = memory.data(STATIC_TABLE_COUNT * 4);

let gStaticArenaPos: i32 = 0;
let gStaticInited: bool = false;

function addStatic(idx: i32, name: string, val: string): void {
  const nOff = gStaticArenaPos;
  const nLen = name.length;
  for (let i: i32 = 0; i < nLen; i++) {
    store<u8>(STATIC_ARENA + <usize>(nOff + i), <u8>name.charCodeAt(i));
  }
  gStaticArenaPos += nLen;

  const vOff = gStaticArenaPos;
  const vLen = val.length;
  for (let i: i32 = 0; i < vLen; i++) {
    store<u8>(STATIC_ARENA + <usize>(vOff + i), <u8>val.charCodeAt(i));
  }
  gStaticArenaPos += vLen;

  store<u16>(STATIC_NAME_OFF + <usize>(idx << 1), <u16>nOff);
  store<u8>(STATIC_NAME_LEN + <usize>idx, <u8>nLen);
  store<u16>(STATIC_VAL_OFF + <usize>(idx << 1), <u16>vOff);
  store<u8>(STATIC_VAL_LEN + <usize>idx, <u8>vLen);
  store<u32>(STATIC_NAME_HASH + <usize>(idx << 2), hashBytes(STATIC_ARENA + <usize>nOff, nLen));
  store<u32>(STATIC_VAL_HASH + <usize>(idx << 2), hashBytes(STATIC_ARENA + <usize>vOff, vLen));
}

export function initStaticTable(): void {
  if (gStaticInited) return;
  gStaticArenaPos = 0;
  // RFC 9204 Appendix A: all 99 static table entries (0..98)
  addStatic(0, ":authority", "");
  addStatic(1, ":path", "/");
  addStatic(2, "age", "0");
  addStatic(3, "content-disposition", "");
  addStatic(4, "content-length", "0");
  addStatic(5, "cookie", "");
  addStatic(6, "date", "");
  addStatic(7, "etag", "");
  addStatic(8, "if-modified-since", "");
  addStatic(9, "if-none-match", "");
  addStatic(10, "last-modified", "");
  addStatic(11, "link", "");
  addStatic(12, "location", "");
  addStatic(13, "referer", "");
  addStatic(14, "set-cookie", "");
  addStatic(15, ":method", "CONNECT");
  addStatic(16, ":method", "DELETE");
  addStatic(17, ":method", "GET");
  addStatic(18, ":method", "HEAD");
  addStatic(19, ":method", "OPTIONS");
  addStatic(20, ":method", "POST");
  addStatic(21, ":method", "PUT");
  addStatic(22, ":scheme", "http");
  addStatic(23, ":scheme", "https");
  addStatic(24, ":status", "103");
  addStatic(25, ":status", "200");
  addStatic(26, ":status", "304");
  addStatic(27, ":status", "404");
  addStatic(28, ":status", "503");
  addStatic(29, "accept", "*/*");
  addStatic(30, "accept", "application/dns-message");
  addStatic(31, "accept-encoding", "gzip, deflate, br");
  addStatic(32, "accept-ranges", "bytes");
  addStatic(33, "access-control-allow-headers", "cache-control");
  addStatic(34, "access-control-allow-headers", "content-type");
  addStatic(35, "access-control-allow-origin", "*");
  addStatic(36, "cache-control", "max-age=0");
  addStatic(37, "cache-control", "max-age=2592000");
  addStatic(38, "cache-control", "max-age=604800");
  addStatic(39, "cache-control", "no-cache");
  addStatic(40, "cache-control", "no-store");
  addStatic(41, "cache-control", "public, max-age=31536000");
  addStatic(42, "content-encoding", "br");
  addStatic(43, "content-encoding", "gzip");
  addStatic(44, "content-type", "application/dns-message");
  addStatic(45, "content-type", "application/javascript");
  addStatic(46, "content-type", "application/json");
  addStatic(47, "content-type", "application/x-www-form-urlencoded");
  addStatic(48, "content-type", "image/gif");
  addStatic(49, "content-type", "image/jpeg");
  addStatic(50, "content-type", "image/png");
  addStatic(51, "content-type", "text/css");
  addStatic(52, "content-type", "text/html; charset=utf-8");
  addStatic(53, "content-type", "text/plain");
  addStatic(54, "content-type", "text/plain;charset=utf-8");
  addStatic(55, "range", "bytes=0-");
  addStatic(56, "strict-transport-security", "max-age=31536000");
  addStatic(57, "strict-transport-security", "max-age=31536000; includesubdomains");
  addStatic(58, "strict-transport-security", "max-age=31536000; includesubdomains; preload");
  addStatic(59, "vary", "accept-encoding");
  addStatic(60, "vary", "origin");
  addStatic(61, "x-content-type-options", "nosniff");
  addStatic(62, "x-xss-protection", "1; mode=block");
  addStatic(63, ":status", "100");
  addStatic(64, ":status", "204");
  addStatic(65, ":status", "206");
  addStatic(66, ":status", "302");
  addStatic(67, ":status", "400");
  addStatic(68, ":status", "403");
  addStatic(69, ":status", "421");
  addStatic(70, ":status", "425");
  addStatic(71, ":status", "500");
  addStatic(72, "accept-language", "");
  addStatic(73, "access-control-allow-credentials", "FALSE");
  addStatic(74, "access-control-allow-credentials", "TRUE");
  addStatic(75, "access-control-allow-headers", "*");
  addStatic(76, "access-control-allow-methods", "get");
  addStatic(77, "access-control-allow-methods", "get, post, options");
  addStatic(78, "access-control-allow-methods", "options");
  addStatic(79, "access-control-expose-headers", "content-length");
  addStatic(80, "access-control-request-headers", "content-type");
  addStatic(81, "access-control-request-method", "get");
  addStatic(82, "access-control-request-method", "post");
  addStatic(83, "alt-svc", "clear");
  addStatic(84, "authorization", "");
  addStatic(85, "content-security-policy", "script-src 'none'; object-src 'none'; base-uri 'none'");
  addStatic(86, "early-data", "1");
  addStatic(87, "expect-ct", "");
  addStatic(88, "forwarded", "");
  addStatic(89, "if-range", "");
  addStatic(90, "origin", "");
  addStatic(91, "purpose", "prefetch");
  addStatic(92, "server", "");
  addStatic(93, "timing-allow-origin", "*");
  addStatic(94, "upgrade-insecure-requests", "1");
  addStatic(95, "user-agent", "");
  addStatic(96, "x-forwarded-for", "");
  addStatic(97, "x-frame-options", "deny");
  addStatic(98, "x-frame-options", "sameorigin");
  gStaticInited = true;
}

@inline
export function staticNamePtr(idx: i32): usize {
  return STATIC_ARENA + <usize>load<u16>(STATIC_NAME_OFF + <usize>(idx << 1));
}

@inline
export function staticNameLen(idx: i32): i32 {
  return <i32>load<u8>(STATIC_NAME_LEN + <usize>idx);
}

@inline
export function staticValPtr(idx: i32): usize {
  return STATIC_ARENA + <usize>load<u16>(STATIC_VAL_OFF + <usize>(idx << 1));
}

@inline
export function staticValLen(idx: i32): i32 {
  return <i32>load<u8>(STATIC_VAL_LEN + <usize>idx);
}

// Returns packed i32: if exact match -> (1 << 16) | idx; if name-only match -> idx; else -1
export function findStatic(namePtr: usize, nameLen: i32, valPtr: usize, valLen: i32): i32 {
  initStaticTable();
  const nh = hashBytes(namePtr, nameLen);
  const vh = hashBytes(valPtr, valLen);
  let nameMatch: i32 = -1;
  for (let i: i32 = 0; i < STATIC_TABLE_COUNT; i++) {
    if (load<u32>(STATIC_NAME_HASH + <usize>(i << 2)) == nh && staticNameLen(i) == nameLen) {
      if (simdBytesEqual(staticNamePtr(i), namePtr, nameLen)) {
        if (nameMatch < 0) nameMatch = i;
        if (load<u32>(STATIC_VAL_HASH + <usize>(i << 2)) == vh && staticValLen(i) == valLen) {
          if (simdBytesEqual(staticValPtr(i), valPtr, valLen)) {
            return (1 << 16) | i;
          }
        }
      }
    }
  }
  return nameMatch;
}
