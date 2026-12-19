import {
  BI_DURATION,
  BI_MATCHES,
  BI_SIZE,
  BI_STARTS_WITH,
  BI_TIMESTAMP,
  BI_TO_INT,
} from "./builtins";
import {
  VAL_DOUBLE,
  VAL_INT,
  VAL_LIST,
  VAL_MAP,
  VAL_STR,
  VAL_TIME,
  allocList,
  allocMap,
  internStr,
  listPush,
  mapSet,
} from "./types";
import {
  COMP_ALL,
  COMP_COUNT_FILTER,
  COMP_EXISTS,
  CelProgram,
  OP_ADD,
  OP_AND,
  OP_CALL_BUILTIN,
  OP_COMP_END,
  OP_COMP_INIT,
  OP_COMP_NEXT,
  OP_COMP_STEP,
  OP_DIV,
  OP_EQ,
  OP_GE,
  OP_GT,
  OP_HALT,
  OP_IN_LIST,
  OP_LT,
  OP_MUL,
  OP_OR,
  OP_PUSH_BOOL,
  OP_PUSH_DBL,
  OP_PUSH_INT,
  OP_PUSH_LOCAL,
  OP_PUSH_STR,
  OP_SELECT_FIELD,
  OP_TERNARY,
} from "./vm";

// Build compiled policy 1:
// (request.auth.claims.role == 'admin' ||
//  ('write:orders' in request.auth.claims.scopes &&
//   request.auth.claims.iat + duration('1h') > request.time)) &&
// request.path.matches('^/api/v[12]/orders/[0-9]+$') &&
// int(request.quota * 100.0) >= 25
export function compilePolicyRbac(): CelProgram {
  const p = new CelProgram();
  const sAuth = internStr("auth");
  const sClaims = internStr("claims");
  const sRole = internStr("role");
  const sAdmin = internStr("admin");
  const sScopes = internStr("scopes");
  const sWriteOrders = internStr("write:orders");
  const sIat = internStr("iat");
  const s1h = internStr("1h");
  const sTime = internStr("time");
  const sPath = internStr("path");
  const sRegex = internStr("^/api/v[12]/orders/[0-9]+$");
  const sQuota = internStr("quota");

  // request.auth.claims.role == 'admin'
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sAuth);
  p.emit(OP_SELECT_FIELD, sClaims);
  p.emit(OP_SELECT_FIELD, sRole);
  p.emit(OP_PUSH_STR, sAdmin);
  p.emit(OP_EQ);

  // 'write:orders' in request.auth.claims.scopes
  p.emit(OP_PUSH_STR, sWriteOrders);
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sAuth);
  p.emit(OP_SELECT_FIELD, sClaims);
  p.emit(OP_SELECT_FIELD, sScopes);
  p.emit(OP_IN_LIST);

  // request.auth.claims.iat + duration('1h') > request.time
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sAuth);
  p.emit(OP_SELECT_FIELD, sClaims);
  p.emit(OP_SELECT_FIELD, sIat);
  p.emit(OP_CALL_BUILTIN, BI_TIMESTAMP, 1);
  p.emit(OP_PUSH_STR, s1h);
  p.emit(OP_CALL_BUILTIN, BI_DURATION, 1);
  p.emit(OP_ADD);
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sTime);
  p.emit(OP_GT);

  p.emit(OP_AND);
  p.emit(OP_OR);

  // request.path.matches('^/api/v[12]/orders/[0-9]+$')
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sPath);
  p.emit(OP_PUSH_STR, sRegex);
  p.emit(OP_CALL_BUILTIN, BI_MATCHES, 2);
  p.emit(OP_AND);

  // int(request.quota * 100.0) >= 25
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sQuota);
  p.emit(OP_PUSH_DBL, 0, 0, 0, 100.0);
  p.emit(OP_MUL);
  p.emit(OP_CALL_BUILTIN, BI_TO_INT, 1);
  p.emit(OP_PUSH_INT, 0, 0, 25);
  p.emit(OP_GE);
  p.emit(OP_AND);

  p.emit(OP_HALT);
  return p;
}

// Build compiled policy 2 (Comprehension + short-circuit error absorption):
// request.auth.claims.scopes.all(s, s.startsWith('read:') || s.startsWith('write:')) &&
// request.resource.labels.exists(l, l == 'prod' || l == 'pci') &&
// (request.auth.claims.missing_field == 'x' && false) == false
export function compilePolicyComprehension(): CelProgram {
  const p = new CelProgram();
  const sAuth = internStr("auth");
  const sClaims = internStr("claims");
  const sScopes = internStr("scopes");
  const sRead = internStr("read:");
  const sWrite = internStr("write:");
  const sResource = internStr("resource");
  const sLabels = internStr("labels");
  const sProd = internStr("prod");
  const sPci = internStr("pci");
  const sMissing = internStr("missing_field");
  const sX = internStr("x");

  // scopes.all(s, s.startsWith('read:') || s.startsWith('write:'))
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sAuth);
  p.emit(OP_SELECT_FIELD, sClaims);
  p.emit(OP_SELECT_FIELD, sScopes);
  p.emit(OP_COMP_INIT, COMP_ALL, 1, 2); // iter=loc1, accu=loc2
  const loop1 = p.emit(OP_COMP_NEXT, 0, 0, 0);
  p.emit(OP_PUSH_LOCAL, 1);
  p.emit(OP_PUSH_STR, sRead);
  p.emit(OP_CALL_BUILTIN, BI_STARTS_WITH, 2);
  p.emit(OP_PUSH_LOCAL, 1);
  p.emit(OP_PUSH_STR, sWrite);
  p.emit(OP_CALL_BUILTIN, BI_STARTS_WITH, 2);
  p.emit(OP_OR);
  p.emit(OP_COMP_STEP, 0, 0, loop1);
  const end1 = p.emit(OP_COMP_END);
  p.patchImm(loop1, end1);

  // resource.labels.exists(l, l == 'prod' || l == 'pci')
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sResource);
  p.emit(OP_SELECT_FIELD, sLabels);
  p.emit(OP_COMP_INIT, COMP_EXISTS, 3, 4);
  const loop2 = p.emit(OP_COMP_NEXT, 0, 0, 0);
  p.emit(OP_PUSH_LOCAL, 3);
  p.emit(OP_PUSH_STR, sProd);
  p.emit(OP_EQ);
  p.emit(OP_PUSH_LOCAL, 3);
  p.emit(OP_PUSH_STR, sPci);
  p.emit(OP_EQ);
  p.emit(OP_OR);
  p.emit(OP_COMP_STEP, 0, 0, loop2);
  const end2 = p.emit(OP_COMP_END);
  p.patchImm(loop2, end2);

  p.emit(OP_AND);

  // CEL error-absorbing &&: (request.auth.claims.missing_field == 'x' && false) == false
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sAuth);
  p.emit(OP_SELECT_FIELD, sClaims);
  p.emit(OP_SELECT_FIELD, sMissing);
  p.emit(OP_PUSH_STR, sX);
  p.emit(OP_EQ);
  p.emit(OP_PUSH_BOOL, 0, 0, 0);
  p.emit(OP_AND); // evaluates to false despite missing_field error!
  p.emit(OP_PUSH_BOOL, 0, 0, 0);
  p.emit(OP_EQ);
  p.emit(OP_AND);

  // Count filtered scores + size(scopes) check
  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sAuth);
  p.emit(OP_SELECT_FIELD, sClaims);
  p.emit(OP_SELECT_FIELD, sScopes);
  p.emit(OP_CALL_BUILTIN, BI_SIZE, 1);
  p.emit(OP_PUSH_INT, 0, 0, 1);
  p.emit(OP_GE);
  p.emit(OP_AND);

  p.emit(OP_HALT);
  return p;
}

// Build compiled policy 3 (Risk score + ternary + count comprehension):
// count(scopes, s.startsWith('write:')) > 0 ? int(quota * 10.0) : 0
export function compilePolicyScore(): CelProgram {
  const p = new CelProgram();
  const sAuth = internStr("auth");
  const sClaims = internStr("claims");
  const sScopes = internStr("scopes");
  const sWrite = internStr("write:");
  const sQuota = internStr("quota");

  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sAuth);
  p.emit(OP_SELECT_FIELD, sClaims);
  p.emit(OP_SELECT_FIELD, sScopes);
  p.emit(OP_COMP_INIT, COMP_COUNT_FILTER, 1, 2);
  const loop1 = p.emit(OP_COMP_NEXT, 0, 0, 0);
  p.emit(OP_PUSH_LOCAL, 1);
  p.emit(OP_PUSH_STR, sWrite);
  p.emit(OP_CALL_BUILTIN, BI_STARTS_WITH, 2);
  p.emit(OP_COMP_STEP, 0, 0, loop1);
  const end1 = p.emit(OP_COMP_END);
  p.patchImm(loop1, end1);

  p.emit(OP_PUSH_INT, 0, 0, 0);
  p.emit(OP_GT);

  p.emit(OP_PUSH_LOCAL, 0);
  p.emit(OP_SELECT_FIELD, sQuota);
  p.emit(OP_PUSH_DBL, 0, 0, 0, 10.0);
  p.emit(OP_MUL);
  p.emit(OP_PUSH_DBL, 0, 0, 0, 1.5);
  p.emit(OP_DIV);
  p.emit(OP_CALL_BUILTIN, BI_TO_INT, 1);

  p.emit(OP_PUSH_INT, 0, 0, 0);
  p.emit(OP_TERNARY);
  p.emit(OP_HALT);
  return p;
}

export function buildRequestContext(seed: i32): i32 {
  const sAuth = internStr("auth");
  const sClaims = internStr("claims");
  const sRole = internStr("role");
  const sScopes = internStr("scopes");
  const sIat = internStr("iat");
  const sTime = internStr("time");
  const sPath = internStr("path");
  const sQuota = internStr("quota");
  const sResource = internStr("resource");
  const sLabels = internStr("labels");

  const roles = ["viewer", "editor", "admin", "service"];
  const paths = [
    "/api/v1/orders/4821",
    "/api/v2/orders/903",
    "/api/v1/users/12",
    "/api/v2/orders/abc",
  ];
  const scopeOpts = ["read:orders", "write:orders", "read:users", "admin:all"];
  const labelOpts = ["dev", "staging", "prod", "pci"];

  const scopesId = allocList();
  listPush(scopesId, VAL_STR, 0, 0.0, internStr(scopeOpts[seed & 1]));
  listPush(scopesId, VAL_STR, 0, 0.0, internStr(scopeOpts[(seed + 1) % 3]));
  if ((seed % 5) == 0) {
    listPush(scopesId, VAL_STR, 0, 0.0, internStr(scopeOpts[3]));
  }

  const labelsId = allocList();
  listPush(labelsId, VAL_STR, 0, 0.0, internStr(labelOpts[seed & 3]));
  listPush(labelsId, VAL_STR, 0, 0.0, internStr(labelOpts[(seed + 2) & 3]));

  const claimsId = allocMap();
  mapSet(claimsId, sRole, VAL_STR, 0, 0.0, internStr(roles[seed & 3]));
  mapSet(claimsId, sScopes, VAL_LIST, 0, 0.0, scopesId);
  mapSet(claimsId, sIat, VAL_INT, 1700000000, 0.0, 0);

  const authId = allocMap();
  mapSet(authId, sClaims, VAL_MAP, 0, 0.0, claimsId);

  const resId = allocMap();
  mapSet(resId, sLabels, VAL_LIST, 0, 0.0, labelsId);

  const reqId = allocMap();
  mapSet(reqId, sAuth, VAL_MAP, 0, 0.0, authId);
  mapSet(reqId, sResource, VAL_MAP, 0, 0.0, resId);
  mapSet(reqId, sTime, VAL_TIME, 1700000000 + i64((seed % 8) * 900), 0.0, 0);
  mapSet(reqId, sPath, VAL_STR, 0, 0.0, internStr(paths[seed & 3]));
  mapSet(reqId, sQuota, VAL_DOUBLE, 0, 0.1 + f64(seed % 10) * 0.15, 0);

  return reqId;
}
