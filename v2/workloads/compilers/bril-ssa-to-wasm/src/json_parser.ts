import {
  BrilOp,
  MAX_ARGS,
  MAX_BLOCKS,
  MAX_FUNCS,
  addInstrRaw,
  blkEnd,
  blkPredCount,
  blkPreds,
  blkStart,
  blkSucc0,
  blkSucc1,
  fnArgCount,
  fnArgVars,
  fnBlkCount,
  fnBlkStart,
  fnInstrCount,
  fnInstrStart,
  fnNameHash,
  gNumBlocks,
  gNumFuncs,
  gNumInstrs,
  gNumLabels,
  gNumVars,
  instrLbl0,
  instrLbl1,
  instrOp,
  internLabel,
  internVar,
  labelBlock,
  resetIR,
  setCounts,
  setInstrArg,
} from "./bril_ir";

// Zero-allocation Bril JSON parser over UTF-16 string slices

@inline
function hashSpan(s: string, start: i32, end: i32): u32 {
  let h: u32 = 2166136261;
  for (let i = start; i < end; i++) {
    h ^= <u32>s.charCodeAt(i);
    h *= 16777619;
  }
  return h;
}

@inline
function matchSpan(s: string, start: i32, end: i32, lit: string): bool {
  const len = end - start;
  if (len != lit.length) return false;
  for (let i = 0; i < len; i++) {
    if (s.charCodeAt(start + i) != lit.charCodeAt(i)) return false;
  }
  return true;
}

function opFromSpan(s: string, start: i32, end: i32): BrilOp {
  const len = end - start;
  if (len == 5 && matchSpan(s, start, end, "const")) return BrilOp.Const;
  if (len == 3 && matchSpan(s, start, end, "add")) return BrilOp.Add;
  if (len == 3 && matchSpan(s, start, end, "sub")) return BrilOp.Sub;
  if (len == 3 && matchSpan(s, start, end, "mul")) return BrilOp.Mul;
  if (len == 3 && matchSpan(s, start, end, "div")) return BrilOp.Div;
  if (len == 2 && matchSpan(s, start, end, "eq")) return BrilOp.Eq;
  if (len == 2 && matchSpan(s, start, end, "lt")) return BrilOp.Lt;
  if (len == 2 && matchSpan(s, start, end, "gt")) return BrilOp.Gt;
  if (len == 2 && matchSpan(s, start, end, "le")) return BrilOp.Le;
  if (len == 2 && matchSpan(s, start, end, "ge")) return BrilOp.Ge;
  if (len == 3 && matchSpan(s, start, end, "not")) return BrilOp.Not;
  if (len == 3 && matchSpan(s, start, end, "and")) return BrilOp.And;
  if (len == 2 && matchSpan(s, start, end, "or")) return BrilOp.Or;
  if (len == 2 && matchSpan(s, start, end, "id")) return BrilOp.Id;
  if (len == 3 && matchSpan(s, start, end, "jmp")) return BrilOp.Jmp;
  if (len == 2 && matchSpan(s, start, end, "br")) return BrilOp.Br;
  if (len == 3 && matchSpan(s, start, end, "ret")) return BrilOp.Ret;
  if (len == 4 && matchSpan(s, start, end, "call")) return BrilOp.Call;
  return BrilOp.Nop;
}

class JsonCursor {
  src: string;
  pos: i32;
  len: i32;

  constructor(src: string) {
    this.src = src;
    this.pos = 0;
    this.len = src.length;
  }

  skipWs(): void {
    while (this.pos < this.len) {
      const c = this.src.charCodeAt(this.pos);
      if (c == 32 || c == 9 || c == 10 || c == 13) this.pos++;
      else break;
    }
  }

  peek(): i32 {
    this.skipWs();
    if (this.pos >= this.len) return -1;
    return this.src.charCodeAt(this.pos);
  }

  expect(ch: i32): bool {
    this.skipWs();
    if (this.pos < this.len && this.src.charCodeAt(this.pos) == ch) {
      this.pos++;
      return true;
    }
    return false;
  }

  // Returns [start, end) encoded as (start << 16) | end (or -1 on fail)
  readStringSpan(): i64 {
    this.skipWs();
    if (this.pos >= this.len || this.src.charCodeAt(this.pos) != 34) return -1;
    this.pos++;
    const start = this.pos;
    while (this.pos < this.len) {
      const c = this.src.charCodeAt(this.pos);
      if (c == 92) {
        this.pos += 2;
        continue;
      }
      if (c == 34) {
        const end = this.pos;
        this.pos++;
        return ((<i64>start) << 16) | (<i64>end);
      }
      this.pos++;
    }
    return -1;
  }

  readIntOrBool(): i64 {
    this.skipWs();
    if (this.pos >= this.len) return 0;
    const c = this.src.charCodeAt(this.pos);
    if (c == 116) { // true
      this.pos += 4;
      return 1;
    }
    if (c == 102) { // false
      this.pos += 5;
      return 0;
    }
    let neg = false;
    if (c == 45) {
      neg = true;
      this.pos++;
    }
    let val: i64 = 0;
    while (this.pos < this.len) {
      const d = this.src.charCodeAt(this.pos);
      if (d >= 48 && d <= 57) {
        val = val * 10 + (d - 48);
        this.pos++;
      } else break;
    }
    return neg ? -val : val;
  }

  skipValue(): void {
    const c = this.peek();
    if (c == 34) {
      this.readStringSpan();
    } else if (c == 123) { // '{'
      this.pos++;
      if (this.peek() == 125) {
        this.pos++;
        return;
      }
      while (this.pos < this.len) {
        this.readStringSpan();
        this.expect(58); // ':'
        this.skipValue();
        if (this.peek() == 44) this.pos++;
        else break;
      }
      this.expect(125);
    } else if (c == 91) { // '['
      this.pos++;
      if (this.peek() == 93) {
        this.pos++;
        return;
      }
      while (this.pos < this.len) {
        this.skipValue();
        if (this.peek() == 44) this.pos++;
        else break;
      }
      this.expect(93);
    } else {
      while (this.pos < this.len) {
        const ch = this.src.charCodeAt(this.pos);
        if (ch == 44 || ch == 125 || ch == 93 || ch == 32 || ch == 10 || ch == 13 || ch == 9) break;
        this.pos++;
      }
    }
  }
}

const gCur = new JsonCursor("");

export function parseBrilJson(json: string): bool {
  resetIR();
  gCur.src = json;
  gCur.pos = 0;
  gCur.len = json.length;
  const cur = gCur;
  if (!cur.expect(123)) return false; // '{'

  let funcCount: i32 = 0;
  let blkCount: i32 = 0;

  while (cur.pos < cur.len) {
    const keySpan = cur.readStringSpan();
    if (keySpan < 0) break;
    const ks = <i32>(keySpan >> 16);
    const ke = <i32>(keySpan & 0xFFFF);
    if (!cur.expect(58)) return false;

    if (matchSpan(json, ks, ke, "functions")) {
      if (!cur.expect(91)) return false; // '['
      while (cur.peek() == 123 && funcCount < MAX_FUNCS) {
        cur.pos++; // '{'
        const fnIdx = funcCount;
        funcCount++;
        const fnBStart = blkCount;
        const fnIStart = gNumInstrs;
        let argc: u8 = 0;

        unchecked((fnNameHash[fnIdx] = 0));
        unchecked((fnBlkStart[fnIdx] = <i16>fnBStart));
        unchecked((fnInstrStart[fnIdx] = <i16>fnIStart));

        // Reset label count per function while preserving global var table
        setCounts(funcCount, blkCount, gNumInstrs, gNumVars, 0);

        // Start initial entry block
        let curBlk = blkCount;
        blkCount++;
        unchecked((blkStart[curBlk] = <i16>gNumInstrs));
        let needNewBlock = false;

        while (cur.pos < cur.len) {
          const fkSpan = cur.readStringSpan();
          if (fkSpan < 0) break;
          const fks = <i32>(fkSpan >> 16);
          const fke = <i32>(fkSpan & 0xFFFF);
          if (!cur.expect(58)) return false;

          if (matchSpan(json, fks, fke, "name")) {
            const ns = cur.readStringSpan();
            if (ns >= 0) {
              unchecked((fnNameHash[fnIdx] = hashSpan(json, <i32>(ns >> 16), <i32>(ns & 0xFFFF))));
            }
          } else if (matchSpan(json, fks, fke, "args")) {
            if (!cur.expect(91)) return false;
            while (cur.peek() == 123) {
              cur.pos++;
              while (cur.pos < cur.len) {
                const akSpan = cur.readStringSpan();
                if (akSpan < 0) break;
                cur.expect(58);
                if (matchSpan(json, <i32>(akSpan >> 16), <i32>(akSpan & 0xFFFF), "name")) {
                  const vn = cur.readStringSpan();
                  if (vn >= 0 && argc < <u8>MAX_ARGS) {
                    const vid = internVar(hashSpan(json, <i32>(vn >> 16), <i32>(vn & 0xFFFF)));
                    unchecked((fnArgVars[fnIdx * MAX_ARGS + <i32>argc] = vid));
                    argc++;
                  }
                } else {
                  cur.skipValue();
                }
                if (cur.peek() == 44) cur.pos++;
                else break;
              }
              cur.expect(125);
              if (cur.peek() == 44) cur.pos++;
              else break;
            }
            cur.expect(93);
          } else if (matchSpan(json, fks, fke, "instrs")) {
            if (!cur.expect(91)) return false;
            while (cur.peek() == 123) {
              cur.pos++;
              let isLabel = false;
              let lblId: i16 = -1;
              let op = BrilOp.Nop;
              let dest: i16 = -1;
              let val: i64 = 0;
              let a0: i16 = -1;
              let a1: i16 = -1;
              let a2: i16 = -1;
              let a3: i16 = -1;
              let aCnt: u8 = 0;
              let l0: i16 = -1;
              let l1: i16 = -1;
              let lCnt: i32 = 0;

              while (cur.pos < cur.len) {
                const ikSpan = cur.readStringSpan();
                if (ikSpan < 0) break;
                const iks = <i32>(ikSpan >> 16);
                const ike = <i32>(ikSpan & 0xFFFF);
                cur.expect(58);

                if (matchSpan(json, iks, ike, "label")) {
                  const ls = cur.readStringSpan();
                  if (ls >= 0) {
                    isLabel = true;
                    lblId = internLabel(hashSpan(json, <i32>(ls >> 16), <i32>(ls & 0xFFFF)));
                  }
                } else if (matchSpan(json, iks, ike, "op")) {
                  const os = cur.readStringSpan();
                  if (os >= 0) op = opFromSpan(json, <i32>(os >> 16), <i32>(os & 0xFFFF));
                } else if (matchSpan(json, iks, ike, "dest")) {
                  const ds = cur.readStringSpan();
                  if (ds >= 0) dest = internVar(hashSpan(json, <i32>(ds >> 16), <i32>(ds & 0xFFFF)));
                } else if (matchSpan(json, iks, ike, "value")) {
                  val = cur.readIntOrBool();
                } else if (matchSpan(json, iks, ike, "args")) {
                  cur.expect(91);
                  while (cur.peek() == 34) {
                    const aspan = cur.readStringSpan();
                    const vid = internVar(hashSpan(json, <i32>(aspan >> 16), <i32>(aspan & 0xFFFF)));
                    if (aCnt == 0) a0 = vid;
                    else if (aCnt == 1) a1 = vid;
                    else if (aCnt == 2) a2 = vid;
                    else if (aCnt == 3) a3 = vid;
                    aCnt++;
                    if (cur.peek() == 44) cur.pos++;
                    else break;
                  }
                  cur.expect(93);
                } else if (matchSpan(json, iks, ike, "labels")) {
                  cur.expect(91);
                  while (cur.peek() == 34) {
                    const lspan = cur.readStringSpan();
                    const lid = internLabel(hashSpan(json, <i32>(lspan >> 16), <i32>(lspan & 0xFFFF)));
                    if (lCnt == 0) l0 = lid;
                    else if (lCnt == 1) l1 = lid;
                    lCnt++;
                    if (cur.peek() == 44) cur.pos++;
                    else break;
                  }
                  cur.expect(93);
                } else {
                  cur.skipValue();
                }

                if (cur.peek() == 44) cur.pos++;
                else break;
              }
              cur.expect(125);

              if (isLabel) {
                // Close current block if it already has instructions
                if (gNumInstrs > <i32>unchecked(blkStart[curBlk]) || needNewBlock) {
                  unchecked((blkEnd[curBlk] = <i16>gNumInstrs));
                  if (blkCount < MAX_BLOCKS) {
                    const nextB = blkCount;
                    blkCount++;
                    if (!needNewBlock) {
                      unchecked((blkSucc0[curBlk] = <i16>nextB));
                    }
                    curBlk = nextB;
                    unchecked((blkStart[curBlk] = <i16>gNumInstrs));
                  }
                }
                if (lblId >= 0) {
                  unchecked((labelBlock[lblId] = <i16>curBlk));
                }
                needNewBlock = false;
              } else {
                if (needNewBlock && blkCount < MAX_BLOCKS) {
                  unchecked((blkEnd[curBlk] = <i16>gNumInstrs));
                  const nextB = blkCount;
                  blkCount++;
                  curBlk = nextB;
                  unchecked((blkStart[curBlk] = <i16>gNumInstrs));
                  needNewBlock = false;
                }
                const idx = addInstrRaw(<u8>op, dest, aCnt, a0, a1, val, l0, l1, <i16>curBlk);
                if (idx >= 0 && aCnt > 2) {
                  setInstrArg(idx, 2, a2);
                  setInstrArg(idx, 3, a3);
                }
                if (op == BrilOp.Jmp || op == BrilOp.Br || op == BrilOp.Ret) {
                  needNewBlock = true;
                }
              }

              if (cur.peek() == 44) cur.pos++;
              else break;
            }
            cur.expect(93);
          } else {
            cur.skipValue();
          }

          if (cur.peek() == 44) cur.pos++;
          else break;
        }
        cur.expect(125);
        unchecked((blkEnd[curBlk] = <i16>gNumInstrs));
        unchecked((fnArgCount[fnIdx] = argc));
        unchecked((fnBlkCount[fnIdx] = <i16>(blkCount - fnBStart)));
        unchecked((fnInstrCount[fnIdx] = <i16>(gNumInstrs - fnIStart)));

        // Resolve label IDs in jmp/br to block IDs and populate CFG edges
        for (let b = fnBStart; b < blkCount; b++) {
          const s = <i32>unchecked(blkStart[b]);
          const e = <i32>unchecked(blkEnd[b]);
          if (e > s) {
            const last = e - 1;
            const lop = <BrilOp>unchecked(instrOp[last]);
            if (lop == BrilOp.Jmp) {
              const lid = <i32>unchecked(instrLbl0[last]);
              const target = lid >= 0 ? unchecked(labelBlock[lid]) : <i16>-1;
              unchecked((instrLbl0[last] = target));
              unchecked((blkSucc0[b] = target));
            } else if (lop == BrilOp.Br) {
              const lid0 = <i32>unchecked(instrLbl0[last]);
              const lid1 = <i32>unchecked(instrLbl1[last]);
              const t0 = lid0 >= 0 ? unchecked(labelBlock[lid0]) : <i16>-1;
              const t1 = lid1 >= 0 ? unchecked(labelBlock[lid1]) : <i16>-1;
              unchecked((instrLbl0[last] = t0));
              unchecked((instrLbl1[last] = t1));
              unchecked((blkSucc0[b] = t0));
              unchecked((blkSucc1[b] = t1));
            }
          }
          // Fallthrough if no explicit terminator and next block exists
          if (unchecked(blkSucc0[b]) < 0 && b + 1 < blkCount) {
            const hasRet = e > s && unchecked(instrOp[e - 1]) == <u8>BrilOp.Ret;
            if (!hasRet) unchecked((blkSucc0[b] = <i16>(b + 1)));
          }
        }

        // Record predecessors
        for (let b = fnBStart; b < blkCount; b++) {
          const s0 = <i32>unchecked(blkSucc0[b]);
          const s1 = <i32>unchecked(blkSucc1[b]);
          if (s0 >= fnBStart && s0 < blkCount) {
            const pc = <i32>unchecked(blkPredCount[s0]);
            if (pc < 4) {
              unchecked((blkPreds[s0 * 4 + pc] = <i16>b));
              unchecked((blkPredCount[s0] = <u8>(pc + 1)));
            }
          }
          if (s1 >= fnBStart && s1 < blkCount && s1 != s0) {
            const pc = <i32>unchecked(blkPredCount[s1]);
            if (pc < 4) {
              unchecked((blkPreds[s1 * 4 + pc] = <i16>b));
              unchecked((blkPredCount[s1] = <u8>(pc + 1)));
            }
          }
        }

        if (cur.peek() == 44) cur.pos++;
        else break;
      }
      cur.expect(93);
    } else {
      cur.skipValue();
    }

    if (cur.peek() == 44) cur.pos++;
    else break;
  }

  setCounts(funcCount, blkCount, gNumInstrs, gNumVars, gNumLabels);
  return funcCount > 0;
}
