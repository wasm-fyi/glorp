import { abort } from "./abort";
import { buildJsonnetCorpus } from "./corpus";
import { lexJsonnet } from "./lexer";
import {
  ast_count_nodes,
  ast_hash_node,
  ast_reset,
  compCount,
  localCount,
  parseErrors,
  parseJsonnetProgram,
  plusMergeCount,
} from "./parser";

@inline
function mix(h: u32, v: u32): u32 {
  return (h ^ v) * 16777619;
}

export function benchmark(): u32 {
  const _keepAbort = abort;
  const corpus = buildJsonnetCorpus();
  let h: u32 = 2166136261;

  for (let round: i32 = 0; round < 16; round++) {
    for (let i: i32 = 0; i < corpus.length; i++) {
      ast_reset();
      const nTok = lexJsonnet(corpus[i]);
      const root = parseJsonnetProgram();
      if (parseErrors != 0 || plusMergeCount == 0 || compCount == 0 || localCount == 0) {
        return <u32>(0xDEAD0000 | (i << 8) | (parseErrors & 0xFF));
      }
      const astH = ast_hash_node(root);
      const nodeCnt = ast_count_nodes();
      h = mix(h, <u32>(astH & 0xFFFFFFFF));
      h = mix(h, <u32>((astH >> 32) & 0xFFFFFFFF));
      h = mix(h, <u32>nTok);
      h = mix(h, <u32>nodeCnt);
      h = mix(h, <u32>plusMergeCount);
      h = mix(h, <u32>compCount);
      h = mix(h, <u32>localCount);
    }
  }

  return h;
}
