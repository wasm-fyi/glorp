#include "graph_vm.h"
#include <string.h>

void graph_vm_init(DspGraphVM* vm) {
    memset(vm, 0, sizeof(*vm));
}

int graph_vm_add_node(DspGraphVM* vm, const DspNode* node) {
    if (vm->num_nodes >= DSP_MAX_NODES) return -1;
    uint32_t idx = vm->num_nodes++;
    vm->nodes[idx] = *node;
    vm->nodes[idx].active = 1;
    return (int)idx;
}

// Topologically sort nodes by bus producer->consumer dependencies (Kahn's algorithm)
// and emit linear VM bytecode schedule.
bool graph_vm_compile(DspGraphVM* vm) {
    int8_t bus_producer[DSP_MAX_BUSES];
    for (int b = 0; b < DSP_MAX_BUSES; ++b) bus_producer[b] = -1;

    for (uint32_t i = 0; i < vm->num_nodes; ++i) {
        int8_t ob = vm->nodes[i].out_bus;
        if (ob >= 0 && ob < DSP_MAX_BUSES) {
            bus_producer[ob] = (int8_t)i;
        }
    }

    uint8_t indeg[DSP_MAX_NODES];
    uint8_t adj[DSP_MAX_NODES][DSP_MAX_NODES];
    memset(indeg, 0, sizeof(indeg));
    memset(adj, 0, sizeof(adj));

    for (uint32_t i = 0; i < vm->num_nodes; ++i) {
        int8_t ba = vm->nodes[i].in_bus_a;
        int8_t bb = vm->nodes[i].in_bus_b;
        if (ba >= 0 && bus_producer[ba] >= 0 && bus_producer[ba] != (int8_t)i) {
            uint8_t p = (uint8_t)bus_producer[ba];
            if (!adj[p][i]) {
                adj[p][i] = 1;
                indeg[i]++;
            }
        }
        if (bb >= 0 && bus_producer[bb] >= 0 && bus_producer[bb] != (int8_t)i) {
            uint8_t p = (uint8_t)bus_producer[bb];
            if (!adj[p][i]) {
                adj[p][i] = 1;
                indeg[i]++;
            }
        }
    }

    uint8_t queue[DSP_MAX_NODES];
    uint32_t qh = 0, qt = 0;
    for (uint32_t i = 0; i < vm->num_nodes; ++i) {
        if (indeg[i] == 0) queue[qt++] = (uint8_t)i;
    }

    vm->code_len = 0;
    // Clear master output bus
    vm->code[vm->code_len++] = (GraphVmInstr){VM_OP_CLEAR_BUS, vm->master_bus, 0, 0.0f};

    uint32_t emitted = 0;
    while (qh < qt) {
        uint8_t u = queue[qh++];
        emitted++;
        vm->code[vm->code_len++] = (GraphVmInstr){VM_OP_EVAL_NODE, u, 0, 1.0f};
        for (uint32_t v = 0; v < vm->num_nodes; ++v) {
            if (adj[u][v]) {
                indeg[v]--;
                if (indeg[v] == 0) queue[qt++] = (uint8_t)v;
            }
        }
    }
    if (emitted != vm->num_nodes) return false;

    vm->code[vm->code_len++] = (GraphVmInstr){VM_OP_END, 0, 0, 0.0f};
    return true;
}

void graph_vm_process_quantum(DspGraphVM* vm) {
    for (uint32_t pc = 0; pc < vm->code_len; ++pc) {
        const GraphVmInstr* ins = &vm->code[pc];
        vm->opcodes_executed++;
        switch (ins->op) {
        case VM_OP_CLEAR_BUS:
            dsp_bus_clear(&vm->buses[ins->arg_a]);
            break;
        case VM_OP_EVAL_NODE:
            dsp_eval_node(&vm->nodes[ins->arg_a], vm->buses);
            break;
        case VM_OP_ACCUM_BUS:
            dsp_bus_mix_add_simd(&vm->buses[ins->arg_a], &vm->buses[ins->arg_b], ins->gain);
            break;
        case VM_OP_END:
        default:
            vm->quanta_rendered++;
            return;
        }
    }
    vm->quanta_rendered++;
}
