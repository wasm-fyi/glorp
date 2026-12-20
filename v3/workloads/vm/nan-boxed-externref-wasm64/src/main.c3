module main;

import nanbox;
import cap_table;
import vm;
import corpus;

cap_table::CapTable g_caps;
vm::VMState g_vm;
vm::BytecodeProg g_prog;

fn ulong fnv64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong benchmark() @export("benchmark") {
    cap_table::init(&g_caps);
    g_vm = {};
    g_vm.trace_hash = 14695981039346656037;

    ulong h = 14695981039346656037;

    for (int round = 0; round < 16; round++) {
        corpus::build_prog_mixed_loop(&g_prog, 18 + (round % 9));
        nanbox::Value r1 = vm::exec_prog(&g_vm, &g_caps, &g_prog);
        h = fnv64(h, r1);

        corpus::build_prog_cap_bridge(&g_prog, (short)(round * 29 + 11));
        nanbox::Value r2 = vm::exec_prog(&g_vm, &g_caps, &g_prog);
        h = fnv64(h, r2);
    }

    h = fnv64(h, g_caps.audit_log_hash);
    h = fnv64(h, (ulong)g_caps.revocations);
    h = fnv64(h, (ulong)g_caps.denials);
    h = fnv64(h, (ulong)g_vm.steps);
    h = fnv64(h, (ulong)g_vm.traps);
    h = fnv64(h, g_vm.trace_hash);
    return h;
}
