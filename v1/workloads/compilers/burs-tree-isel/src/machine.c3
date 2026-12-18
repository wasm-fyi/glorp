module machine;

import ir;

const usz MAX_INSNS = 2048;
const usz MAX_VREGS = 512;

enum MOp : char {
    MOVI,
    MOVR,
    LEA,
    LOAD,
    STORE_R,
    STORE_I,
    ADD_R,
    ADD_I,
    ADD_M,
    SUB_R,
    SUB_I,
    SUB_M,
    MUL_R,
    MUL_I,
    SHL_I,
    AND_R,
    AND_I,
    AND_M,
    OR_R,
    OR_I,
    OR_M,
    XOR_R,
    XOR_I,
    XOR_M,
    CMP_EQ_R,
    CMP_EQ_I,
    CMP_LT_R,
    CMP_LT_I,
    CMOV,
}

struct AddrMode {
    int base_reg;   // -1 if none
    int idx_reg;    // -1 if none
    uint scale;     // 1, 2, 4, 8 (when idx_reg >= 0)
    long disp;
}

struct MInsn {
    MOp op;
    int dst;
    int src1;
    int src2;
    long imm;
    AddrMode addr;
}

struct MachineSeq {
    MInsn[MAX_INSNS] insns;
    uint count;
    int next_vreg;
}

fn void mseq_reset(MachineSeq* ms, int num_arg_regs) {
    ms.count = 0;
    ms.next_vreg = num_arg_regs;
}

fn int mseq_new_vreg(MachineSeq* ms) {
    int r = ms.next_vreg;
    ms.next_vreg += 1;
    return r;
}

fn void mseq_emit(MachineSeq* ms, MInsn ins) {
    if (ms.count < MAX_INSNS) {
        ms.insns[ms.count] = ins;
        ms.count += 1;
    }
}

fn long eval_addr(long* vregs, AddrMode* a) {
    long addr = a.disp;
    if (a.base_reg >= 0) addr += vregs[a.base_reg];
    if (a.idx_reg >= 0) addr += vregs[a.idx_reg] * (long)a.scale;
    return addr;
}

fn long machine_exec(MachineSeq* ms, long* args, long* mem_io, int result_vreg) {
    long[MAX_VREGS] vregs;
    for (usz i = 0; i < ir::MAX_ARGS; i++) {
        vregs[i] = args[i];
    }
    bool flag = false;

    for (uint i = 0; i < ms.count; i++) {
        MInsn* ins = &ms.insns[i];
        switch (ins.op) {
            case MOp.MOVI:
                vregs[ins.dst] = ins.imm;
            case MOp.MOVR:
                vregs[ins.dst] = vregs[ins.src1];
            case MOp.LEA:
                vregs[ins.dst] = eval_addr(&vregs[0], &ins.addr);
            case MOp.LOAD: {
                long a = eval_addr(&vregs[0], &ins.addr);
                vregs[ins.dst] = mem_io[((usz)a >> 3) & (ir::MAX_SIM_MEM - 1)];
            }
            case MOp.STORE_R: {
                long a = eval_addr(&vregs[0], &ins.addr);
                mem_io[((usz)a >> 3) & (ir::MAX_SIM_MEM - 1)] = vregs[ins.src1];
            }
            case MOp.STORE_I: {
                long a = eval_addr(&vregs[0], &ins.addr);
                mem_io[((usz)a >> 3) & (ir::MAX_SIM_MEM - 1)] = ins.imm;
            }
            case MOp.ADD_R: vregs[ins.dst] = vregs[ins.src1] + vregs[ins.src2];
            case MOp.ADD_I: vregs[ins.dst] = vregs[ins.src1] + ins.imm;
            case MOp.ADD_M: {
                long a = eval_addr(&vregs[0], &ins.addr);
                vregs[ins.dst] = vregs[ins.src1] + mem_io[((usz)a >> 3) & (ir::MAX_SIM_MEM - 1)];
            }
            case MOp.SUB_R: vregs[ins.dst] = vregs[ins.src1] - vregs[ins.src2];
            case MOp.SUB_I: vregs[ins.dst] = vregs[ins.src1] - ins.imm;
            case MOp.SUB_M: {
                long a = eval_addr(&vregs[0], &ins.addr);
                vregs[ins.dst] = vregs[ins.src1] - mem_io[((usz)a >> 3) & (ir::MAX_SIM_MEM - 1)];
            }
            case MOp.MUL_R: vregs[ins.dst] = vregs[ins.src1] * vregs[ins.src2];
            case MOp.MUL_I: vregs[ins.dst] = vregs[ins.src1] * ins.imm;
            case MOp.SHL_I: vregs[ins.dst] = vregs[ins.src1] << (uint)(ins.imm & 63);
            case MOp.AND_R: vregs[ins.dst] = vregs[ins.src1] & vregs[ins.src2];
            case MOp.AND_I: vregs[ins.dst] = vregs[ins.src1] & ins.imm;
            case MOp.AND_M: {
                long a = eval_addr(&vregs[0], &ins.addr);
                vregs[ins.dst] = vregs[ins.src1] & mem_io[((usz)a >> 3) & (ir::MAX_SIM_MEM - 1)];
            }
            case MOp.OR_R:  vregs[ins.dst] = vregs[ins.src1] | vregs[ins.src2];
            case MOp.OR_I:  vregs[ins.dst] = vregs[ins.src1] | ins.imm;
            case MOp.OR_M: {
                long a = eval_addr(&vregs[0], &ins.addr);
                vregs[ins.dst] = vregs[ins.src1] | mem_io[((usz)a >> 3) & (ir::MAX_SIM_MEM - 1)];
            }
            case MOp.XOR_R: vregs[ins.dst] = vregs[ins.src1] ^ vregs[ins.src2];
            case MOp.XOR_I: vregs[ins.dst] = vregs[ins.src1] ^ ins.imm;
            case MOp.XOR_M: {
                long a = eval_addr(&vregs[0], &ins.addr);
                vregs[ins.dst] = vregs[ins.src1] ^ mem_io[((usz)a >> 3) & (ir::MAX_SIM_MEM - 1)];
            }
            case MOp.CMP_EQ_R: flag = (vregs[ins.src1] == vregs[ins.src2]);
            case MOp.CMP_EQ_I: flag = (vregs[ins.src1] == ins.imm);
            case MOp.CMP_LT_R: flag = (vregs[ins.src1] < vregs[ins.src2]);
            case MOp.CMP_LT_I: flag = (vregs[ins.src1] < ins.imm);
            case MOp.CMOV:
                vregs[ins.dst] = flag ? vregs[ins.src1] : vregs[ins.src2];
        }
    }

    return result_vreg >= 0 ? vregs[result_vreg] : 0;
}
