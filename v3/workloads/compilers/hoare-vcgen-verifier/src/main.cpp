#include "hoare.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static const char HOARE_SUITE_JSON[] = R"JSON([
  {
    "pre": {"k":"and","l":{"k":"cmp","op":">=","l":"n","r":0},"r":{"k":"forall","var":"k","body":{"k":"cmp","op":"==","l":"n","r":"n"}}},
    "post": {"k":"and","l":{"k":"cmp","op":"<=","l":0,"r":"sum"},"r":{"k":"cmp","op":"==","l":"i","r":"n"}},
    "body": {
      "s":"seq",
      "a":{"s":"seq","a":{"s":"assign","var":"i","val":0},"b":{"s":"assign","var":"sum","val":0}},
      "b":{
        "s":"while",
        "cond":{"k":"cmp","op":"<","l":"i","r":"n"},
        "inv":{"k":"and","l":{"k":"cmp","op":"<=","l":0,"r":"i"},"r":{"k":"and","l":{"k":"cmp","op":"<=","l":"i","r":"n"},"r":{"k":"cmp","op":"<=","l":0,"r":"sum"}}},
        "body":{
          "s":"seq",
          "a":{"s":"assign","var":"sum","val":{"op":"+","l":"sum","r":"i"}},
          "b":{"s":"assign","var":"i","val":{"op":"+","l":"i","r":1}}
        }
      }
    }
  },
  {
    "pre": {"k":"and","l":{"k":"cmp","op":"==","l":"x","r":5},"r":{"k":"cmp","op":"==","l":"y","r":9}},
    "post": {"k":"and","l":{"k":"cmp","op":"==","l":"x","r":9},"r":{"k":"cmp","op":"==","l":"y","r":5}},
    "body": {
      "s":"seq",
      "a":{"s":"assign","var":"k","val":"x"},
      "b":{"s":"seq",
        "a":{"s":"assign","var":"x","val":"y"},
        "b":{"s":"assign","var":"y","val":"k"}
      }
    }
  },
  {
    "pre": {"k":"cmp","op":">","l":"x","r":0},
    "post": {"k":"cmp","op":">=","l":"y","r":1},
    "body": {
      "s":"if",
      "cond":{"k":"cmp","op":">=","l":"x","r":10},
      "then":{"s":"seq","a":{"s":"assign","var":"y","val":{"op":"-","l":"x","r":9}},"b":{"s":"assert","cond":{"k":"cmp","op":">=","l":"y","r":1}}},
      "else":{"s":"assign","var":"y","val":"x"}
    }
  },
  {
    "pre": {"k":"cmp","op":"==","l":"x","r":4},
    "post": {"k":"forall","var":"i","body":{"k":"cmp","op":"==","l":"x","r":4}},
    "body": {
      "s":"seq",
      "a":{"s":"assign","var":"y","val":{"op":"*","l":"x","r":1}},
      "b":{"s":"assign","var":"x","val":{"op":"+","l":"y","r":0}}
    }
  }
])JSON";

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t acc = 0x6a09e667f3bcc908ULL;

    for (int round = 0; round < 24; round++) {
        glorp_heap_reset();
        gc_fol_reset();

        HoareProc procs[8];
        int n = parse_hoare_suite_json(HOARE_SUITE_JSON, sizeof(HOARE_SUITE_JSON) - 1, procs, 8);

        for (int i = 0; i < n; i++) {
            VCReport rep;
            memset(&rep, 0, sizeof(rep));
            generate_vcs(&procs[i], &rep);

            for (int j = 0; j < rep.num_obligations; j++) {
                int32_t fh = gc_fol_hash(rep.obligations[j]);
                acc = XXH64(&fh, sizeof(fh), acc + static_cast<uint64_t>(j + 1));
            }
            uint32_t meta[4] = {
                static_cast<uint32_t>(rep.num_obligations),
                static_cast<uint32_t>(rep.simplified_tautologies),
                static_cast<uint32_t>(rep.split_subgoals),
                static_cast<uint32_t>(rep.gc_nodes)
            };
            acc = XXH64(meta, sizeof(meta), acc ^ static_cast<uint64_t>(round * 17 + i));
        }
    }
    return acc;
}
