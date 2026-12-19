module workgroup;

import core.simd;
import spirv_types;
import subgroup_simd;

@nogc nothrow:

// Dispatch a compiled SPIR-V compute shader across `num_wgs` workgroups.
// Each workgroup has 4 lockstep 4-lane subgroups (16 invocations) synchronizing at OpControlBarrier.
void dispatch_compute(SpirvVM* vm, const(SpvInst)* prog, uint prog_len, uint num_wgs) {
    for (uint w = 0; w < num_wgs; w++) {
        // Clear workgroup shared memory & init subgroups
        for (uint i = 0; i < SHARED_MEM_SIZE * 4; i++) {
            vm.wg.shared_mem[i] = 0.0f;
        }
        vm.wg.barrier_arrived = 0;
        for (uint s = 0; s < SUBGROUPS_PER_WG; s++) {
            SubgroupState* sg = &vm.wg.subgroups[s];
            sg.pc = 0;
            sg.subgroup_id = s;
            sg.wg_id = w;
            sg.at_barrier = false;
            sg.finished = false;
            sg.exec_mask = splat_i4(-1);
        }

        // Cooperative barrier-synchronized subgroup round-robin execution
        uint safety = 0;
        while (safety < 4096) {
            safety += 1;
            uint active_cnt = 0;
            uint finished_cnt = 0;

            for (uint s = 0; s < SUBGROUPS_PER_WG; s++) {
                SubgroupState* sg = &vm.wg.subgroups[s];
                if (sg.finished) {
                    finished_cnt += 1;
                    continue;
                }
                if (sg.at_barrier) {
                    continue;
                }
                active_cnt += 1;
                uint steps = 0;
                while (steps < 256) {
                    steps += 1;
                    if (exec_subgroup_step(vm, sg, prog, prog_len)) {
                        break;
                    }
                }
            }

            if (finished_cnt == SUBGROUPS_PER_WG) {
                break;
            }

            // Release ControlBarrier once all subgroups in the workgroup have arrived
            if (vm.wg.barrier_arrived == SUBGROUPS_PER_WG) {
                vm.wg.barrier_arrived = 0;
                for (uint s = 0; s < SUBGROUPS_PER_WG; s++) {
                    vm.wg.subgroups[s].at_barrier = false;
                }
            } else if (active_cnt == 0) {
                // Break if remaining subgroups finished asymmetrically
                break;
            }
        }
    }
}
