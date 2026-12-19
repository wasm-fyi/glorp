module main;

import sam_parser;
import pileup_heap;

fn ulong benchmark() @export("benchmark") {
    sam_parser::init_reference_and_reads();

    uint excl_std = sam_parser::SAM_UNMAPPED |
                    sam_parser::SAM_SECONDARY |
                    sam_parser::SAM_QCFAIL |
                    sam_parser::SAM_DUP |
                    sam_parser::SAM_SUPPLEMENTARY;

    // Pass 1: Standard pileup (MAPQ >= 20, BaseQ >= 20, require paired)
    ulong h1 = pileup_heap::run_pileup(20, 20, sam_parser::SAM_PAIRED, excl_std);

    // Pass 2: Strict pileup (MAPQ >= 35, BaseQ >= 25, require proper pair)
    uint req_strict = sam_parser::SAM_PAIRED | sam_parser::SAM_PROPER_PAIR;
    ulong h2 = pileup_heap::run_pileup(35, 25, req_strict, excl_std);

    return (h1 ^ h2) * 1099511628211;
}
