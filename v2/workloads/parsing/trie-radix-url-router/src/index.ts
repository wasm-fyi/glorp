import "./abort";
import {
  METHOD_GET,
  METHOD_POST,
  resetRouter,
  addRoute,
  matchRoute,
  outParamCount,
  hashMatchedParams,
  getParamValEquals,
  getNumNodes,
  totalSplits,
  invokeHandler,
} from "./router";
import { installApiRoutes, BENCH_QUERIES } from "./corpus";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

function verifyKat(): u64 {
  resetRouter();
  installApiRoutes();

  // 1. Static beats :param
  if (matchRoute(METHOD_GET, "/api/v2/users/new") != 111 || outParamCount != 0) {
    return 0xDEAD0001;
  }

  // 2. Partial static match must backtrack to :id
  if (matchRoute(METHOD_GET, "/api/v2/users/newman") != 113 || outParamCount != 1) {
    return 0xDEAD0002;
  }
  if (!getParamValEquals(0, "newman")) return 0xDEAD0003;

  // 3. Multi-param extraction
  if (matchRoute(METHOD_GET, "/api/v2/orgs/wasmfyi/repos/glorp/issues/991") != 127 || outParamCount != 3) {
    return 0xDEAD0004;
  }
  if (!getParamValEquals(0, "wasmfyi") || !getParamValEquals(1, "glorp") || !getParamValEquals(2, "991")) {
    return 0xDEAD0005;
  }

  // 4. Catchall extraction after params
  if (
    matchRoute(METHOD_GET, "/api/v2/orgs/acme/repos/core/blob/src/net/http.ts") != 129 ||
    outParamCount != 3
  ) {
    return 0xDEAD0006;
  }
  if (!getParamValEquals(2, "src/net/http.ts")) return 0xDEAD0007;

  // 5. Method mismatch & 404
  if (matchRoute(METHOD_POST, "/api/v2/users/new") != -1) return 0xDEAD0008;
  if (matchRoute(METHOD_GET, "/nonexistent/route") != -1) return 0xDEAD0009;

  // 6. Verify Patricia splits actually occurred
  if (totalSplits < 4 || getNumNodes() < 20) return 0xDEAD000A;

  return 0;
}

export function benchmark(): u64 {
  const err = verifyKat();
  if (err != 0) return err;

  let h: u64 = 0xcbf29ce484222325;
  h = mix64(h, <u64>getNumNodes());
  h = mix64(h, <u64>totalSplits);

  // Run 16 rounds of full route-table queries
  const qLen = BENCH_QUERIES.length;
  for (let round: i32 = 0; round < 16; round++) {
    for (let i: i32 = 0; i < qLen; i++) {
      const q = unchecked(BENCH_QUERIES[i]);
      const rid = matchRoute(q.method, q.path);
      h = mix64(h, <u64>(rid + 1000));
      h = mix64(h, <u64>outParamCount);
      if (rid >= 0) {
        h = hashMatchedParams(h);
        h = mix64(h, invokeHandler(<u32>rid, outParamCount));
      }
    }
  }

  // Also test dynamic route insertion after initial build + re-verify
  addRoute(METHOD_GET, "/api/v2/users/:id/tokens/:tid", 200);
  const dyn = matchRoute(METHOD_GET, "/api/v2/users/77/tokens/tok_9");
  if (dyn != 200 || outParamCount != 2) return 0xDEAD0020;
  h = mix64(h, <u64>dyn);
  h = hashMatchedParams(h);

  return h;
}
