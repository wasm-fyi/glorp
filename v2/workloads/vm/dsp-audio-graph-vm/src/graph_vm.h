#ifndef GRAPH_VM_H
#define GRAPH_VM_H

#include "dsp_nodes.h"

#define DSP_MAX_NODES 24
#define DSP_MAX_BUSES 16
#define DSP_MAX_INSTRS 64

typedef enum {
    VM_OP_END = 0,
    VM_OP_CLEAR_BUS,
    VM_OP_EVAL_NODE,
    VM_OP_ACCUM_BUS
} GraphVmOp;

typedef struct {
    uint8_t op;
    uint8_t arg_a;
    uint8_t arg_b;
    float   gain;
} GraphVmInstr;

typedef struct {
    DspNode      nodes[DSP_MAX_NODES];
    uint32_t     num_nodes;
    AudioBus     buses[DSP_MAX_BUSES];
    GraphVmInstr code[DSP_MAX_INSTRS];
    uint32_t     code_len;
    uint8_t      master_bus;
    uint64_t     quanta_rendered;
    uint64_t     opcodes_executed;
} DspGraphVM;

void graph_vm_init(DspGraphVM* vm);
int  graph_vm_add_node(DspGraphVM* vm, const DspNode* node);
bool graph_vm_compile(DspGraphVM* vm);
void graph_vm_process_quantum(DspGraphVM* vm);

#endif
