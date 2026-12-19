module main;

import bytecode;
import state;
import story;

bytecode::InkStory g_story;
state::InkVmState g_vm;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong hash_output(ulong h, char* buf, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= (ulong)buf[i];
        h *= 1099511628211;
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    story::build_detective_story(&g_story);
    ulong h = 14695981039346656037;

    // Run 12 deterministic playthroughs across different choice selection policies
    for (uint run = 0; run < 12; run++) {
        state::vm_reset(&g_vm, &g_story);
        state::record_visit(&g_vm, 0);

        uint turn = 0;
        while (turn < 16) {
            int yielded = state::vm_step_until_yield(&g_vm);
            if (yielded == 0 || g_vm.num_choices == 0) break;

            uint pick = 0;
            if ((run & 3) == 0) {
                // Policy A: explore well + brazier + unlock vault (pick middle/last non-leave choice)
                pick = g_vm.num_choices > 1 ? 1 : 0;
            } else if ((run & 3) == 1) {
                // Policy B: always pick last available choice
                pick = g_vm.num_choices - 1;
            } else if ((run & 3) == 2) {
                // Policy C: alternating index modulo available choices
                pick = (turn + run) % g_vm.num_choices;
            } else {
                // Policy D: try gate first, then gather key & torch, then gate tunnel
                pick = (turn == 0) ? 0 : ((g_vm.num_choices > 1) ? 1 : 0);
            }

            if (!state::vm_choose(&g_vm, pick)) break;
            turn++;
        }

        h = hash_output(h, &g_vm.out_buf[0], g_vm.out_len);
        h = fnv1a64(h, (ulong)g_vm.vars[story::VAR_GOLD]);
        h = fnv1a64(h, (ulong)g_vm.choices_taken);
        h = fnv1a64(h, (ulong)g_vm.tunnels_entered);
        h = fnv1a64(h, (ulong)state::get_visits(&g_vm, 1));
        h = fnv1a64(h, (ulong)g_vm.steps);
    }

    return h;
}
