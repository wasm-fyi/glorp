import "./abort";
import {
  nodeCount,
  outBuf,
  outLen,
  resetAllArenas,
  resetParseAndOut,
  setSrcFromString,
} from "./buffers";
import { populateEdgeFragments, setupRequestContext, TEMPLATE_ECOMMERCE, TEMPLATE_PORTAL } from "./esi_corpus";
import { evalNode } from "./esi_eval";
import { parseEsiDocument } from "./esi_parser";

function fnv1a64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function hashOutBuffer(h: u64): u64 {
  let acc = fnv1a64(h, <u64><u32>outLen);
  for (let i = 0; i < outLen; i++) {
    acc = fnv1a64(acc, <u64>load<u8>(outBuf + <usize>i));
  }
  return acc;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // Run 8 request profiles x 2 ESI templates (plus repeated edge cache misses/hits)
  for (let p: i32 = 0; p < 8; p++) {
    resetAllArenas();
    populateEdgeFragments();
    setupRequestContext(p);

    // Template 1: E-commerce page
    setSrcFromString(TEMPLATE_ECOMMERCE);
    const root1 = parseEsiDocument();
    evalNode(root1, 0);
    if (outLen < 120) return 0xDEAD0001;
    h = fnv1a64(h, <u64><u32>nodeCount);
    h = hashOutBuffer(h);

    // Template 2: Personalized portal page
    resetParseAndOut();
    setSrcFromString(TEMPLATE_PORTAL);
    const root2 = parseEsiDocument();
    evalNode(root2, 0);
    if (outLen < 50) return 0xDEAD0002;
    h = fnv1a64(h, <u64><u32>nodeCount);
    h = hashOutBuffer(h);
  }

  return h;
}
