module rules;

const uint INF_COST = 0x3FFFFFFF;
const usz NUM_NTS = 9;

enum Nt : char {
    STMT,
    REG,
    IMM,
    SHIFT_IMM, // constant 1, 2, or 3 (scale 2, 4, 8)
    DISP,      // 32-bit signed displacement
    BASE_IDX,  // base + (idx << scale)
    ADDR,      // full addressing mode [base + idx*scale + disp]
    MEM,       // LOAD(ADDR) folded as ALU RHS
    CC,        // condition code flags
}

enum RuleId : char {
    NONE,
    // Leaf rules
    R_IMM_CONST,
    R_DISP_CONST,
    R_SHIFT_CONST,
    R_REG_ARG,
    R_ADDR_LOCAL,
    // Chain rules
    R_REG_FROM_IMM,
    R_REG_FROM_ADDR,
    R_REG_FROM_MEM,
    R_ADDR_FROM_REG,
    R_ADDR_FROM_BASE_IDX,
    R_STMT_FROM_REG,
    // Addressing mode tree rules
    R_ADDR_REG_DISP,
    R_ADDR_DISP_REG,
    R_ADDR_SUB_DISP,
    R_BASEIDX_ADD_SHL,
    R_BASEIDX_SHL_ADD,
    R_ADDR_BASEIDX_DISP,
    R_ADDR_DISP_BASEIDX,
    R_ADDR_LOCAL_DISP,
    // LEA shortcuts
    R_REG_LEA_BASEIDX,
    R_REG_LEA_ADDR,
    // ALU reg rules
    R_REG_ADD_RR,
    R_REG_ADD_RI,
    R_REG_ADD_IR,
    R_REG_ADD_RM,
    R_REG_ADD_MR,
    R_REG_SUB_RR,
    R_REG_SUB_RI,
    R_REG_SUB_RM,
    R_REG_MUL_RR,
    R_REG_MUL_RI,
    R_REG_SHL_RI,
    R_REG_AND_RR,
    R_REG_AND_RI,
    R_REG_AND_RM,
    R_REG_OR_RR,
    R_REG_OR_RI,
    R_REG_OR_RM,
    R_REG_XOR_RR,
    R_REG_XOR_RI,
    R_REG_XOR_RM,
    // Load / Store / Compare / Select
    R_MEM_LOAD,
    R_REG_LOAD_ADDR,
    R_STMT_STORE_RR,
    R_STMT_STORE_RI,
    R_CC_EQ_RR,
    R_CC_EQ_RI,
    R_CC_LT_RR,
    R_CC_LT_RI,
    R_REG_SELECT,
}

struct ChainRule {
    Nt target;
    Nt source;
    uint cost;
    RuleId rule;
}

const ChainRule[6] CHAIN_RULES = {
    { Nt.REG,  Nt.IMM,      1, RuleId.R_REG_FROM_IMM },
    { Nt.REG,  Nt.ADDR,     1, RuleId.R_REG_FROM_ADDR },
    { Nt.REG,  Nt.MEM,      3, RuleId.R_REG_FROM_MEM },
    { Nt.ADDR, Nt.REG,      0, RuleId.R_ADDR_FROM_REG },
    { Nt.ADDR, Nt.BASE_IDX, 0, RuleId.R_ADDR_FROM_BASE_IDX },
    { Nt.STMT, Nt.REG,      0, RuleId.R_STMT_FROM_REG },
};
