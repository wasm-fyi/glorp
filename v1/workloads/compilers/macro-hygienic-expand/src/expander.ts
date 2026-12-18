import {
  NODE_INT,
  NODE_NIL,
  NODE_PAIR,
  NODE_SYM,
  SYM_ADD,
  SYM_BEGIN,
  SYM_DEFINE_SYNTAX,
  SYM_ELLIPSIS,
  SYM_EQ,
  SYM_IF,
  SYM_LAMBDA,
  SYM_LET,
  SYM_LT,
  SYM_MUL,
  SYM_QUOTE,
  SYM_SUB,
  SYM_SYNTAX_RULES,
  SYM_UNDERSCORE,
  flipScopeTree,
  listReverse,
  mkInt,
  mkPair,
  mkSym,
  nodeA,
  nodeB,
  nodeKind,
} from "./ast";
import {
  BIND_LEXICAL,
  BIND_MACRO,
  BIND_PRIM,
  addBinding,
  emptyScopeSet,
  freshScope,
  getBindingId,
  getBindingKind,
  getBindingPayload,
  resolveBindingIndex,
  scopeSetAdd,
} from "./scopes";

const MAX_MACROS: i32 = 64;
const MAX_RULES: i32 = 256;
// Macro record: numRules (i32), firstRule (i32), literalsNode (i32) => 12 bytes
const MACRO_MEM: usize = memory.data(MAX_MACROS * 12);
// Rule record: pattern (i32), template (i32) => 8 bytes
const RULE_MEM: usize = memory.data(MAX_RULES * 8);

// Pattern match environment: pvar symId (i32), depth (i32: 0=single, 1=list), valNode (i32) => 12 bytes
const MAX_PVARS: i32 = 512;
const PVAR_MEM: usize = memory.data(MAX_PVARS * 12);

// Evaluation environment frames: bindingId (i32), value (i32), parentFrame (i32) => 12 bytes
const MAX_ENV_ENTRIES: i32 = 4096;
const ENV_MEM: usize = memory.data(MAX_ENV_ENTRIES * 12);

// Closure table: paramList (i32), bodyList (i32), envFrame (i32) => 12 bytes
const MAX_CLOSURES: i32 = 512;
const CLOSURE_MEM: usize = memory.data(MAX_CLOSURES * 12);

const PRIM_ADD: i32 = 1;
const PRIM_SUB: i32 = 2;
const PRIM_MUL: i32 = 3;
const PRIM_LT: i32 = 4;
const PRIM_EQ: i32 = 5;

let numMacros: i32 = 0;
let numRules: i32 = 0;
let numEnvEntries: i32 = 0;
let numClosures: i32 = 0;
let expansionCounter: i32 = 0;

export function resetExpander(): void {
  numMacros = 0;
  numRules = 0;
  numEnvEntries = 0;
  numClosures = 0;
  expansionCounter = 0;

  const empty = emptyScopeSet();
  addBinding(SYM_ADD, empty, BIND_PRIM, PRIM_ADD);
  addBinding(SYM_SUB, empty, BIND_PRIM, PRIM_SUB);
  addBinding(SYM_MUL, empty, BIND_PRIM, PRIM_MUL);
  addBinding(SYM_LT, empty, BIND_PRIM, PRIM_LT);
  addBinding(SYM_EQ, empty, BIND_PRIM, PRIM_EQ);
}

export function getExpansionCounter(): i32 {
  return expansionCounter;
}

function isEllipsis(node: i32): bool {
  return nodeKind(node) == NODE_SYM && nodeA(node) == SYM_ELLIPSIS;
}

function isLiteralInSet(symNode: i32, literals: i32): bool {
  let cur = literals;
  const targetSym = nodeA(symNode);
  while (nodeKind(cur) == NODE_PAIR) {
    const lit = nodeA(cur);
    if (nodeKind(lit) == NODE_SYM && nodeA(lit) == targetSym) {
      return true;
    }
    cur = nodeB(cur);
  }
  return false;
}

function literalsEqual(inputSym: i32, patLitSym: i32): bool {
  if (nodeA(inputSym) != nodeA(patLitSym)) return false;
  const bi1 = resolveBindingIndex(nodeA(inputSym), nodeB(inputSym));
  const bi2 = resolveBindingIndex(nodeA(patLitSym), nodeB(patLitSym));
  return bi1 == bi2;
}

function matchPattern(
  pat: i32,
  input: i32,
  literals: i32,
  pvarBase: i32,
  pvarCount: i32
): i32 {
  const pk = nodeKind(pat);
  if (pk == NODE_SYM) {
    const symId = nodeA(pat);
    if (symId == SYM_UNDERSCORE) {
      return pvarCount;
    }
    if (isLiteralInSet(pat, literals)) {
      if (nodeKind(input) == NODE_SYM && literalsEqual(input, pat)) {
        return pvarCount;
      }
      return -1;
    }
    // Pattern variable binds input node at depth 0
    if (pvarBase + pvarCount >= MAX_PVARS) return -1;
    const p = PVAR_MEM + <usize>((pvarBase + pvarCount) * 12);
    store<i32>(p + 0, symId);
    store<i32>(p + 4, 0);
    store<i32>(p + 8, input);
    return pvarCount + 1;
  }
  if (pk == NODE_INT) {
    if (nodeKind(input) == NODE_INT && nodeA(input) == nodeA(pat)) {
      return pvarCount;
    }
    return -1;
  }
  if (pk == NODE_NIL) {
    return nodeKind(input) == NODE_NIL ? pvarCount : -1;
  }
  if (pk == NODE_PAIR) {
    // Check for ellipsis pattern: (subpat ... . rest)
    const patRest = nodeB(pat);
    if (nodeKind(patRest) == NODE_PAIR && isEllipsis(nodeA(patRest))) {
      const subpat = nodeA(pat);
      const afterEllipsis = nodeB(patRest);
      // Tail length after ellipsis (usually 0)
      let tailLen: i32 = 0;
      let t = afterEllipsis;
      while (nodeKind(t) == NODE_PAIR) {
        tailLen++;
        t = nodeB(t);
      }
      // Count input list elements
      let inLen: i32 = 0;
      let ic = input;
      while (nodeKind(ic) == NODE_PAIR) {
        inLen++;
        ic = nodeB(ic);
      }
      if (inLen < tailLen) return -1;
      const repCount = inLen - tailLen;

      // Collect pattern variable symIds inside subpat
      const subStart = pvarCount;
      // Match each repetition into temporary pvar slots and aggregate into depth-1 lists
      let curIn = input;
      // First record variable slots with empty lists by matching subpat once or scanning subpat
      const pvarIdsStart = pvarBase + pvarCount;
      const numSubVars = collectPatVars(subpat, literals, pvarIdsStart);
      if (numSubVars < 0) return -1;
      for (let v: i32 = 0; v < numSubVars; v++) {
        const vp = PVAR_MEM + <usize>((pvarIdsStart + v) * 12);
        store<i32>(vp + 4, 1); // depth 1
        store<i32>(vp + 8, 0); // empty rev list
      }
      pvarCount += numSubVars;

      const tempBase = pvarBase + pvarCount;
      for (let r: i32 = 0; r < repCount; r++) {
        const elem = nodeA(curIn);
        curIn = nodeB(curIn);
        const mc = matchPattern(subpat, elem, literals, tempBase, 0);
        if (mc < 0) return -1;
        // Append matched values to corresponding depth-1 pvar lists
        for (let v: i32 = 0; v < numSubVars; v++) {
          const vp = PVAR_MEM + <usize>((pvarIdsStart + v) * 12);
          const targetSym = load<i32>(vp + 0);
          for (let tv: i32 = 0; tv < mc; tv++) {
            const tp = PVAR_MEM + <usize>((tempBase + tv) * 12);
            if (load<i32>(tp + 0) == targetSym) {
              const curList = load<i32>(vp + 8);
              store<i32>(vp + 8, mkPair(load<i32>(tp + 8), curList));
              break;
            }
          }
        }
      }
      // Reverse accumulated repetition lists
      for (let v: i32 = 0; v < numSubVars; v++) {
        const vp = PVAR_MEM + <usize>((pvarIdsStart + v) * 12);
        store<i32>(vp + 8, listReverse(load<i32>(vp + 8)));
      }
      return matchPattern(afterEllipsis, curIn, literals, pvarBase, pvarCount);
    }

    if (nodeKind(input) != NODE_PAIR) return -1;
    const c1 = matchPattern(nodeA(pat), nodeA(input), literals, pvarBase, pvarCount);
    if (c1 < 0) return -1;
    return matchPattern(nodeB(pat), nodeB(input), literals, pvarBase, c1);
  }
  return -1;
}

function collectPatVars(pat: i32, literals: i32, outBase: i32): i32 {
  return collectPatVarsRec(pat, literals, outBase, 0);
}

function collectPatVarsRec(pat: i32, literals: i32, outBase: i32, count: i32): i32 {
  const k = nodeKind(pat);
  if (k == NODE_SYM) {
    const s = nodeA(pat);
    if (s == SYM_UNDERSCORE || s == SYM_ELLIPSIS || isLiteralInSet(pat, literals)) {
      return count;
    }
    if (outBase + count >= MAX_PVARS) return -1;
    const p = PVAR_MEM + <usize>((outBase + count) * 12);
    store<i32>(p + 0, s);
    store<i32>(p + 4, 0);
    store<i32>(p + 8, 0);
    return count + 1;
  }
  if (k == NODE_PAIR) {
    const c1 = collectPatVarsRec(nodeA(pat), literals, outBase, count);
    if (c1 < 0) return -1;
    return collectPatVarsRec(nodeB(pat), literals, outBase, c1);
  }
  return count;
}

function lookupPvar(symId: i32, pvarBase: i32, pvarCount: i32): i32 {
  for (let i: i32 = 0; i < pvarCount; i++) {
    const p = PVAR_MEM + <usize>((pvarBase + i) * 12);
    if (load<i32>(p + 0) == symId) return i;
  }
  return -1;
}

function findDepth1Len(tmpl: i32, pvarBase: i32, pvarCount: i32): i32 {
  const k = nodeKind(tmpl);
  if (k == NODE_SYM) {
    const idx = lookupPvar(nodeA(tmpl), pvarBase, pvarCount);
    if (idx >= 0) {
      const p = PVAR_MEM + <usize>((pvarBase + idx) * 12);
      if (load<i32>(p + 4) == 1) {
        let len: i32 = 0;
        let cur = load<i32>(p + 8);
        while (nodeKind(cur) == NODE_PAIR) {
          len++;
          cur = nodeB(cur);
        }
        return len;
      }
    }
    return -1;
  }
  if (k == NODE_PAIR) {
    const l1 = findDepth1Len(nodeA(tmpl), pvarBase, pvarCount);
    if (l1 >= 0) return l1;
    return findDepth1Len(nodeB(tmpl), pvarBase, pvarCount);
  }
  return -1;
}

function transcribe(
  tmpl: i32,
  pvarBase: i32,
  pvarCount: i32,
  repIdx: i32,
  introScope: i32
): i32 {
  const k = nodeKind(tmpl);
  if (k == NODE_SYM) {
    const symId = nodeA(tmpl);
    const idx = lookupPvar(symId, pvarBase, pvarCount);
    if (idx >= 0) {
      const p = PVAR_MEM + <usize>((pvarBase + idx) * 12);
      const depth = load<i32>(p + 4);
      if (depth == 0) {
        return load<i32>(p + 8);
      }
      let cur = load<i32>(p + 8);
      let r: i32 = 0;
      while (nodeKind(cur) == NODE_PAIR && r < repIdx) {
        cur = nodeB(cur);
        r++;
      }
      return nodeKind(cur) == NODE_PAIR ? nodeA(cur) : 0;
    }
    // Fresh macro-introduced identifier: stamp with introScope!
    return mkSym(symId, nodeB(tmpl));
  }
  if (k == NODE_PAIR) {
    const rest = nodeB(tmpl);
    if (nodeKind(rest) == NODE_PAIR && isEllipsis(nodeA(rest))) {
      const subTmpl = nodeA(tmpl);
      const after = nodeB(rest);
      const count = findDepth1Len(subTmpl, pvarBase, pvarCount);
      let tailNode = transcribe(after, pvarBase, pvarCount, repIdx, introScope);
      if (count <= 0) return tailNode;
      let rev: i32 = 0;
      for (let i: i32 = 0; i < count; i++) {
        rev = mkPair(transcribe(subTmpl, pvarBase, pvarCount, i, introScope), rev);
      }
      // Append rev reversed onto tailNode
      let out = tailNode;
      let cur = rev;
      while (nodeKind(cur) == NODE_PAIR) {
        out = mkPair(nodeA(cur), out);
        cur = nodeB(cur);
      }
      return out;
    }
    return mkPair(
      transcribe(nodeA(tmpl), pvarBase, pvarCount, repIdx, introScope),
      transcribe(nodeB(tmpl), pvarBase, pvarCount, repIdx, introScope)
    );
  }
  return tmpl;
}

function compileSyntaxRules(form: i32): i32 {
  if (numMacros >= MAX_MACROS) return -1;
  // (syntax-rules (lit ...) (pat tmpl) ...)
  const args = nodeB(form);
  const literals = nodeA(args);
  let rulesList = nodeB(args);

  const mid = numMacros++;
  const firstRule = numRules;
  let rCount: i32 = 0;
  while (nodeKind(rulesList) == NODE_PAIR && numRules < MAX_RULES) {
    const rulePair = nodeA(rulesList);
    const pat = nodeA(rulePair);
    const tmpl = nodeA(nodeB(rulePair));
    const rp = RULE_MEM + <usize>(numRules * 8);
    store<i32>(rp + 0, pat);
    store<i32>(rp + 4, tmpl);
    numRules++;
    rCount++;
    rulesList = nodeB(rulesList);
  }

  const mp = MACRO_MEM + <usize>(mid * 12);
  store<i32>(mp + 0, rCount);
  store<i32>(mp + 4, firstRule);
  store<i32>(mp + 8, literals);
  return mid;
}

function applyMacro(macroId: i32, callForm: i32): i32 {
  const mp = MACRO_MEM + <usize>(macroId * 12);
  const rCount = load<i32>(mp + 0);
  const firstRule = load<i32>(mp + 4);
  const literals = load<i32>(mp + 8);

  const introScope = freshScope();
  const markedInput = flipScopeTree(callForm, introScope);

  for (let i: i32 = 0; i < rCount; i++) {
    const rp = RULE_MEM + <usize>((firstRule + i) * 8);
    const pat = load<i32>(rp + 0);
    const tmpl = load<i32>(rp + 4);
    const matched = matchPattern(pat, markedInput, literals, 0, 0);
    if (matched >= 0) {
      expansionCounter++;
      const rawOut = transcribe(tmpl, 0, matched, -1, introScope);
      return flipScopeTree(rawOut, introScope);
    }
  }
  return callForm;
}

function addLexScopeToTree(node: i32, scope: i32): i32 {
  const k = nodeKind(node);
  if (k == NODE_SYM) {
    return mkSym(nodeA(node), scopeSetAdd(nodeB(node), scope));
  }
  if (k == NODE_PAIR) {
    return mkPair(addLexScopeToTree(nodeA(node), scope), addLexScopeToTree(nodeB(node), scope));
  }
  return node;
}

export function expandForm(form: i32, depth: i32): i32 {
  if (depth > 64) return form;
  const k = nodeKind(form);
  if (k != NODE_PAIR) return form;

  const head = nodeA(form);
  const tail = nodeB(form);

  if (nodeKind(head) == NODE_SYM) {
    const headSym = nodeA(head);
    const bIdx = resolveBindingIndex(headSym, nodeB(head));

    // Macro invocation if resolved to BIND_MACRO
    if (bIdx >= 0 && getBindingKind(bIdx) == BIND_MACRO) {
      const expanded = applyMacro(getBindingPayload(bIdx), form);
      return expandForm(expanded, depth + 1);
    }

    // Core special forms (recognized only when not shadowed by a local binding)
    if (bIdx < 0) {
      if (headSym == SYM_QUOTE) {
        return form;
      }
      if (headSym == SYM_DEFINE_SYNTAX) {
        // (define-syntax name (syntax-rules ...))
        const nameNode = nodeA(tail);
        const rhs = nodeA(nodeB(tail));
        if (nodeKind(rhs) == NODE_PAIR && nodeKind(nodeA(rhs)) == NODE_SYM && nodeA(nodeA(rhs)) == SYM_SYNTAX_RULES) {
          const mid = compileSyntaxRules(rhs);
          addBinding(nodeA(nameNode), nodeB(nameNode), BIND_MACRO, mid);
        }
        return 0;
      }
      if (headSym == SYM_IF) {
        const testE = expandForm(nodeA(tail), depth + 1);
        const tE = expandForm(nodeA(nodeB(tail)), depth + 1);
        const fE = expandForm(nodeA(nodeB(nodeB(tail))), depth + 1);
        return mkPair(head, mkPair(testE, mkPair(tE, mkPair(fE, 0))));
      }
      if (headSym == SYM_BEGIN) {
        return mkPair(head, expandList(tail, depth + 1));
      }
      if (headSym == SYM_LAMBDA) {
        const params = nodeA(tail);
        const body = nodeB(tail);
        const lexScope = freshScope();
        const scopedParams = addLexScopeToTree(params, lexScope);
        let pCur = scopedParams;
        while (nodeKind(pCur) == NODE_PAIR) {
          const pSym = nodeA(pCur);
          if (nodeKind(pSym) == NODE_SYM) {
            addBinding(nodeA(pSym), nodeB(pSym), BIND_LEXICAL, 0);
          }
          pCur = nodeB(pCur);
        }
        const scopedBody = addLexScopeToTree(body, lexScope);
        return mkPair(head, mkPair(scopedParams, expandList(scopedBody, depth + 1)));
      }
      if (headSym == SYM_LET) {
        // (let ((v init) ...) body ...)
        const bindings = nodeA(tail);
        const body = nodeB(tail);
        const lexScope = freshScope();
        let revBinds: i32 = 0;
        let bCur = bindings;
        while (nodeKind(bCur) == NODE_PAIR) {
          const pair = nodeA(bCur);
          const vNode = addLexScopeToTree(nodeA(pair), lexScope);
          const initExpr = expandForm(nodeA(nodeB(pair)), depth + 1);
          if (nodeKind(vNode) == NODE_SYM) {
            addBinding(nodeA(vNode), nodeB(vNode), BIND_LEXICAL, 0);
          }
          revBinds = mkPair(mkPair(vNode, mkPair(initExpr, 0)), revBinds);
          bCur = nodeB(bCur);
        }
        const scopedBody = addLexScopeToTree(body, lexScope);
        return mkPair(head, mkPair(listReverse(revBinds), expandList(scopedBody, depth + 1)));
      }
    }
  }

  return mkPair(expandForm(head, depth + 1), expandList(tail, depth + 1));
}

function expandList(list: i32, depth: i32): i32 {
  let rev: i32 = 0;
  let cur = list;
  while (nodeKind(cur) == NODE_PAIR) {
    rev = mkPair(expandForm(nodeA(cur), depth), rev);
    cur = nodeB(cur);
  }
  return listReverse(rev);
}

// --- Semantic Evaluator over Hygienically Expanded Core AST ---

function envExtend(parent: i32, bid: i32, val: i32): i32 {
  if (numEnvEntries >= MAX_ENV_ENTRIES) return parent;
  const idx = numEnvEntries++;
  const p = ENV_MEM + <usize>(idx * 12);
  store<i32>(p + 0, bid);
  store<i32>(p + 4, val);
  store<i32>(p + 8, parent);
  return idx;
}

function envLookup(envIdx: i32, bid: i32): i32 {
  let cur = envIdx;
  while (cur >= 0) {
    const p = ENV_MEM + <usize>(cur * 12);
    if (load<i32>(p + 0) == bid) {
      return load<i32>(p + 4);
    }
    cur = load<i32>(p + 8);
  }
  return 0;
}

function makeClosure(params: i32, body: i32, envIdx: i32): i32 {
  if (numClosures >= MAX_CLOSURES) return 0;
  const cid = numClosures++;
  const p = CLOSURE_MEM + <usize>(cid * 12);
  store<i32>(p + 0, params);
  store<i32>(p + 4, body);
  store<i32>(p + 8, envIdx);
  // Encode closure ref as negative tagged integer -(cid + 1000000)
  return -(cid + 1000000);
}

export function evalExpanded(expr: i32, envIdx: i32, fuel: i32): i32 {
  if (fuel <= 0 || expr == 0) return 0;
  const k = nodeKind(expr);
  if (k == NODE_INT) return nodeA(expr);
  if (k == NODE_SYM) {
    const bi = resolveBindingIndex(nodeA(expr), nodeB(expr));
    if (bi < 0) return 0;
    if (getBindingKind(bi) == BIND_PRIM) return getBindingPayload(bi);
    return envLookup(envIdx, getBindingId(bi));
  }
  if (k != NODE_PAIR) return 0;

  const head = nodeA(expr);
  const tail = nodeB(expr);
  if (nodeKind(head) == NODE_SYM) {
    const hs = nodeA(head);
    const bi = resolveBindingIndex(hs, nodeB(head));
    if (bi < 0) {
      if (hs == SYM_IF) {
        const c = evalExpanded(nodeA(tail), envIdx, fuel - 1);
        if (c != 0) {
          return evalExpanded(nodeA(nodeB(tail)), envIdx, fuel - 1);
        }
        return evalExpanded(nodeA(nodeB(nodeB(tail))), envIdx, fuel - 1);
      }
      if (hs == SYM_BEGIN) {
        let cur = tail;
        let res: i32 = 0;
        while (nodeKind(cur) == NODE_PAIR) {
          res = evalExpanded(nodeA(cur), envIdx, fuel - 1);
          cur = nodeB(cur);
        }
        return res;
      }
      if (hs == SYM_LAMBDA) {
        return makeClosure(nodeA(tail), nodeB(tail), envIdx);
      }
      if (hs == SYM_LET) {
        let newEnv = envIdx;
        let bCur = nodeA(tail);
        while (nodeKind(bCur) == NODE_PAIR) {
          const pair = nodeA(bCur);
          const vNode = nodeA(pair);
          const vVal = evalExpanded(nodeA(nodeB(pair)), envIdx, fuel - 1);
          const vBi = resolveBindingIndex(nodeA(vNode), nodeB(vNode));
          if (vBi >= 0) {
            newEnv = envExtend(newEnv, getBindingId(vBi), vVal);
          }
          bCur = nodeB(bCur);
        }
        let res: i32 = 0;
        let bodyCur = nodeB(tail);
        while (nodeKind(bodyCur) == NODE_PAIR) {
          res = evalExpanded(nodeA(bodyCur), newEnv, fuel - 1);
          bodyCur = nodeB(bodyCur);
        }
        return res;
      }
    }
  }

  // Function/primitive application
  const fnVal = evalExpanded(head, envIdx, fuel - 1);
  if (fnVal >= 1 && fnVal <= 5) {
    // Primitive
    let a1: i32 = 0;
    let a2: i32 = 0;
    if (nodeKind(tail) == NODE_PAIR) {
      a1 = evalExpanded(nodeA(tail), envIdx, fuel - 1);
      if (nodeKind(nodeB(tail)) == NODE_PAIR) {
        a2 = evalExpanded(nodeA(nodeB(tail)), envIdx, fuel - 1);
      }
    }
    if (fnVal == PRIM_ADD) {
      // Variadic +
      let sum: i32 = 0;
      let cur = tail;
      while (nodeKind(cur) == NODE_PAIR) {
        sum += evalExpanded(nodeA(cur), envIdx, fuel - 1);
        cur = nodeB(cur);
      }
      return sum;
    }
    if (fnVal == PRIM_SUB) return a1 - a2;
    if (fnVal == PRIM_MUL) return a1 * a2;
    if (fnVal == PRIM_LT) return a1 < a2 ? 1 : 0;
    if (fnVal == PRIM_EQ) return a1 == a2 ? 1 : 0;
  }

  if (fnVal <= -1000000) {
    const cid = -fnVal - 1000000;
    const cp = CLOSURE_MEM + <usize>(cid * 12);
    let pCur = load<i32>(cp + 0);
    const body = load<i32>(cp + 4);
    let callEnv = load<i32>(cp + 8);
    let argCur = tail;
    while (nodeKind(pCur) == NODE_PAIR && nodeKind(argCur) == NODE_PAIR) {
      const pSym = nodeA(pCur);
      const argVal = evalExpanded(nodeA(argCur), envIdx, fuel - 1);
      const pBi = resolveBindingIndex(nodeA(pSym), nodeB(pSym));
      if (pBi >= 0) {
        callEnv = envExtend(callEnv, getBindingId(pBi), argVal);
      }
      pCur = nodeB(pCur);
      argCur = nodeB(argCur);
    }
    let res: i32 = 0;
    let bCur = body;
    while (nodeKind(bCur) == NODE_PAIR) {
      res = evalExpanded(nodeA(bCur), callEnv, fuel - 1);
      bCur = nodeB(bCur);
    }
    return res;
  }
  return 0;
}
