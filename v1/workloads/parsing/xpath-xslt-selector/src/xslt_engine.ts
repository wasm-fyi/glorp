// XSLT 1.0-style template rule matcher & XML/text serializer driven by XPath ASTs.
import {
  TEXT_POOL,
  NODESET_POOL,
  OUT_BUF,
  NK_ELEMENT,
  outLen,
  textPtr,
  nsPoolPtr,
  setTextPtr,
  setNsPoolPtr,
  writeQueryLit,
  resetXPathArena,
  outAppendLit,
  outAppendPool,
  outAppendI32,
  nodeKind,
  nodeFirstChild,
  nodeNextSib,
  nodeLocalOff,
  nodeLocalLen,
  fnv64Bytes,
  mix64,
} from "./arena";
import { parseXPath } from "./xpath_ast";
import {
  VT_NODESET,
  VT_NUMBER,
  VT_BOOLEAN,
  VT_STRING,
  resetValStack,
  evalExpr,
  valKind,
  valA,
  valB,
  valNum,
  toStringVal,
  nodeStringValue,
  getStrResOff,
  getStrResLen,
} from "./xpath_eval";

// Execute an XPath query literal against context node, hash its result into acc, and restore transient arenas.
export function evalAndHashQuery(query: string, ctx: i32, acc: u64): u64 {
  const savedText = textPtr;
  resetXPathArena();
  resetValStack();

  const qlen = writeQueryLit(query);
  const ast = parseXPath(qlen);
  const resIdx = evalExpr(ast, ctx, 1, 1);
  const k = valKind(resIdx);
  let h = mix64(acc, <u64>k);

  if (k == VT_NODESET) {
    const start = valA(resIdx);
    const cnt = valB(resIdx);
    h = mix64(h, <u64>cnt);
    for (let i: i32 = 0; i < cnt; i++) {
      const handle = load<i32>(NODESET_POOL + (<usize>(start + i) << 2));
      h = mix64(h, <u64>(<i64>handle));
      const tmpText = textPtr;
      nodeStringValue(handle);
      h = mix64(h, fnv64Bytes(TEXT_POOL, getStrResOff(), getStrResLen()));
      setTextPtr(tmpText);
    }
  } else if (k == VT_NUMBER) {
    const n = valNum(resIdx);
    const scaled: i64 = isNaN(n) ? -999999 : <i64>Math.round(n * 1000.0);
    h = mix64(h, <u64>scaled);
  } else if (k == VT_BOOLEAN) {
    h = mix64(h, <u64>valA(resIdx));
  } else if (k == VT_STRING) {
    h = mix64(h, fnv64Bytes(TEXT_POOL, valA(resIdx), valB(resIdx)));
  }

  setTextPtr(savedText);
  return h;
}

// Declarative XSLT-style projection pass: selects high-value line items via XPath,
// computes ancestor invoice metadata, tax ratios, and emits structured summary XML into OUT_BUF.
export function runXsltProjection(docId: i32): u64 {
  const savedText = textPtr;
  resetXPathArena();
  resetValStack();

  outAppendLit("<report xmlns=\"urn:glorp:report\">\n");

  // Template 1: Select all inv:invoice nodes matching status='approved' or priority >= 2
  const q1Len = writeQueryLit("//inv:invoice[@status='approved' or meta:audit/@priority >= 2]");
  const ast1 = parseXPath(q1Len);
  const invSet = evalExpr(ast1, docId, 1, 1);

  if (valKind(invSet) == VT_NODESET) {
    const invStart = valA(invSet);
    const invCnt = valB(invSet);

    // Copy invoice handles into a tiny local staging area in OUT or evaluate sub-queries safely
    // We snapshot handles into a static buffer so sub-queries can reset XPath arena cleanly.
    const SNAP_MAX: i32 = 512;
    const snapCount = invCnt < SNAP_MAX ? invCnt : SNAP_MAX;
    for (let i: i32 = 0; i < snapCount; i++) {
      store<i32>(SNAP_BUF + (<usize>i << 2), load<i32>(NODESET_POOL + (<usize>(invStart + i) << 2)));
    }

    for (let i: i32 = 0; i < snapCount; i++) {
      const invNode = load<i32>(SNAP_BUF + (<usize>i << 2));
      outAppendLit("  <summary idx=\"");
      outAppendI32(i);
      outAppendLit("\" id=\"");

      // <xsl:value-of select="@id"/>
      emitValueOf("@id", invNode);
      outAppendLit("\" region=\"");
      // <xsl:value-of select="ancestor::catalog/@region"/>
      emitValueOf("ancestor::catalog/@region", invNode);
      outAppendLit("\" subtotal=\"");
      // <xsl:value-of select="sum(inv:lines/inv:item/inv:price)"/>
      emitValueOf("sum(inv:lines/inv:item/inv:price)", invNode);
      outAppendLit("\" items=\"");
      // <xsl:value-of select="count(inv:lines/inv:item[inv:qty > 1])"/>
      emitValueOf("count(inv:lines/inv:item[inv:qty > 1])", invNode);
      outAppendLit("\">");

      // <xsl:for-each select="inv:lines/inv:item[@taxable='true' and inv:price >= 25]">
      emitMatchingSkus("inv:lines/inv:item[@taxable='true' and inv:price >= 25]/@sku", invNode);
      outAppendLit("</summary>\n");
    }
  }

  outAppendLit("</report>\n");
  setTextPtr(savedText);

  let h: u64 = 0x517cc1b727220a95;
  h = mix64(h, <u64>outLen);
  h = mix64(h, fnv64Bytes(OUT_BUF, 0, outLen));
  return h;
}

const SNAP_BUF: usize = memory.data(512 * 4);

function emitValueOf(expr: string, ctx: i32): void {
  const savedText = textPtr;
  resetXPathArena();
  resetValStack();
  const len = writeQueryLit(expr);
  const ast = parseXPath(len);
  const v = evalExpr(ast, ctx, 1, 1);
  toStringVal(v);
  outAppendPool(getStrResOff(), getStrResLen());
  setTextPtr(savedText);
}

function emitMatchingSkus(expr: string, ctx: i32): void {
  const savedText = textPtr;
  resetXPathArena();
  resetValStack();
  const len = writeQueryLit(expr);
  const ast = parseXPath(len);
  const v = evalExpr(ast, ctx, 1, 1);
  if (valKind(v) == VT_NODESET) {
    const st = valA(v);
    const cnt = valB(v);
    for (let i: i32 = 0; i < cnt; i++) {
      if (i > 0) outAppendLit(",");
      const handle = load<i32>(NODESET_POOL + (<usize>(st + i) << 2));
      nodeStringValue(handle);
      outAppendPool(getStrResOff(), getStrResLen());
    }
  }
  setTextPtr(savedText);
}
