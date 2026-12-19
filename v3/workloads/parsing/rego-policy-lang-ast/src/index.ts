import "./abort";
import { lexRego } from "./lexer";
import { parseRegoModule } from "./parser";
import { getRegoCorpus } from "./corpus";

@inline
function mix64(h: u64, v: u64): u64 {
  let x: u64 = (h ^ v) * 0x9e3779b97f4a7c15;
  x = x ^ (x >> 30);
  return x * 0xbf58476d1ce4e5b9;
}

export function benchmark(): u64 {
  let corpus = getRegoCorpus();
  let acc: u64 = 14695981039346656037;

  for (let round: i32 = 0; round < 20; round++) {
    for (let i: i32 = 0; i < corpus.length; i++) {
      let src = corpus[i];
      let tokCnt = lexRego(src);
      let st = parseRegoModule(src, tokCnt);
      if (st.rulesCount == 0 || st.everyCount == 0 || st.someInCount == 0) {
        return 0xDEAD7000 | (<u64>i);
      }
      acc = mix64(acc, st.gcDigest ^ (<u64>round));
      acc = mix64(acc, st.pkgHash);
      acc = mix64(acc, <u64>st.importsCount);
      acc = mix64(acc, <u64>st.rulesCount);
      acc = mix64(acc, <u64>st.everyCount);
      acc = mix64(acc, <u64>st.someInCount);
      acc = mix64(acc, <u64>st.compCount);
      acc = mix64(acc, <u64>st.partialCount);
    }
  }
  return acc;
}
