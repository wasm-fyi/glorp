// Lexer + Dijkstra's shunting-yard infix-to-RPN parser + stack evaluator over synthetic expressions.
const MAX_BUF = 256;
const MAX_TOK = 128;
const N_EXPRS = 160;

const exprBuf = new Uint8Array(MAX_BUF);
const tokKind = new Uint8Array(MAX_TOK); // 0=num, 1='+', 2='-', 3='*', 4='/', 5='(', 6=')'
const tokVal = new Int32Array(MAX_TOK);
const opStack = new Uint8Array(MAX_TOK);
const rpnKind = new Uint8Array(MAX_TOK);
const rpnVal = new Int32Array(MAX_TOK);
const evalStack = new Int32Array(MAX_TOK);

function writeInt(pos, v) {
  let x = v | 0;
  if (x >= 100) {
    exprBuf[pos++] = 48 + ((x / 100) | 0);
    x = x % 100;
    exprBuf[pos++] = 48 + ((x / 10) | 0);
    exprBuf[pos++] = 48 + (x % 10);
  } else if (x >= 10) {
    exprBuf[pos++] = 48 + ((x / 10) | 0);
    exprBuf[pos++] = 48 + (x % 10);
  } else {
    exprBuf[pos++] = 48 + x;
  }
  return pos;
}

function generateExpr(seed) {
  let rng = seed >>> 0;
  let pos = 0;
  const nGroups = 4 + (rng & 3);
  for (let g = 0; g < nGroups; g++) {
    if (g > 0) {
      rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
      const opSel = (rng >>> 28) & 3;
      exprBuf[pos++] = opSel === 0 ? 43 : (opSel === 1 ? 45 : (opSel === 2 ? 42 : 43));
    }
    exprBuf[pos++] = 40; // '('
    const terms = 2 + ((rng >>> 20) & 3);
    for (let t = 0; t < terms; t++) {
      if (t > 0) {
        rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
        const opSel = (rng >>> 26) & 3;
        exprBuf[pos++] = opSel === 0 ? 43 : (opSel === 1 ? 45 : (opSel === 2 ? 42 : 47));
      }
      rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
      const num = 1 + ((rng >>> 16) % 199);
      pos = writeInt(pos, num);
    }
    exprBuf[pos++] = 41; // ')'
  }
  return pos;
}

function prec(op) {
  return (op === 3 || op === 4) ? 2 : 1;
}

function parseAndEval(len) {
  // 1. Lex ASCII buffer into tokens
  let nTok = 0;
  let i = 0;
  while (i < len) {
    const ch = exprBuf[i];
    if (ch >= 48 && ch <= 57) {
      let num = 0;
      while (i < len && exprBuf[i] >= 48 && exprBuf[i] <= 57) {
        num = (num * 10 + (exprBuf[i] - 48)) | 0;
        i++;
      }
      tokKind[nTok] = 0;
      tokVal[nTok] = num;
      nTok++;
    } else {
      let kind = 1;
      if (ch === 43) kind = 1;
      else if (ch === 45) kind = 2;
      else if (ch === 42) kind = 3;
      else if (ch === 47) kind = 4;
      else if (ch === 40) kind = 5;
      else if (ch === 41) kind = 6;
      tokKind[nTok] = kind;
      tokVal[nTok] = 0;
      nTok++;
      i++;
    }
  }

  // 2. Shunting-yard infix -> RPN
  let opTop = 0;
  let rpnLen = 0;
  for (let t = 0; t < nTok; t++) {
    const k = tokKind[t];
    if (k === 0) {
      rpnKind[rpnLen] = 0;
      rpnVal[rpnLen] = tokVal[t];
      rpnLen++;
    } else if (k >= 1 && k <= 4) {
      const p = prec(k);
      while (opTop > 0 && opStack[opTop - 1] !== 5 && prec(opStack[opTop - 1]) >= p) {
        rpnKind[rpnLen] = opStack[--opTop];
        rpnVal[rpnLen] = 0;
        rpnLen++;
      }
      opStack[opTop++] = k;
    } else if (k === 5) {
      opStack[opTop++] = 5;
    } else if (k === 6) {
      while (opTop > 0 && opStack[opTop - 1] !== 5) {
        rpnKind[rpnLen] = opStack[--opTop];
        rpnVal[rpnLen] = 0;
        rpnLen++;
      }
      if (opTop > 0) opTop--;
    }
  }
  while (opTop > 0) {
    rpnKind[rpnLen] = opStack[--opTop];
    rpnVal[rpnLen] = 0;
    rpnLen++;
  }

  // 3. Evaluate RPN stack
  let sp = 0;
  for (let r = 0; r < rpnLen; r++) {
    const k = rpnKind[r];
    if (k === 0) {
      evalStack[sp++] = rpnVal[r];
    } else {
      const b = evalStack[--sp];
      const a = evalStack[--sp];
      let res = 0;
      if (k === 1) res = (a + b) | 0;
      else if (k === 2) res = (a - b) | 0;
      else if (k === 3) res = Math.imul(a, b);
      else res = b === 0 ? a : ((a / b) | 0);
      evalStack[sp++] = res;
    }
  }
  return sp > 0 ? evalStack[0] : 0;
}

function __workloadChecksum() {
  let hash = 2166136261 >>> 0;
  for (let e = 0; e < N_EXPRS; e++) {
    const len = generateExpr((0x41c64e6d + Math.imul(e + 1, 0x9e3779b9)) >>> 0);
    const val = parseAndEval(len) >>> 0;
    hash = Math.imul(hash ^ (val & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((val >>> 16) & 0xffff), 16777619) >>> 0;
  }
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
