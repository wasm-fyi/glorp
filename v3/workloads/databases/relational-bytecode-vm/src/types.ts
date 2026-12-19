// Core VDBE Register File, Instruction Set, and Cursor Type Definitions

// Register Value Tags
export const MEM_NULL: u8 = 0;
export const MEM_INT: u8 = 1;
export const MEM_REAL: u8 = 2;

// Table & Index IDs
export const TBL_CUSTOMERS: i32 = 0;
export const TBL_PRODUCTS: i32 = 1;
export const TBL_ORDERS: i32 = 2;

export const IDX_ORDERS_CUST: i32 = 0;
export const IDX_ORDERS_DAY: i32 = 1;
export const IDX_CUST_REGION: i32 = 2;

// Cursor Kinds
export const CUR_CLOSED: u8 = 0;
export const CUR_TABLE: u8 = 1;
export const CUR_INDEX: u8 = 2;
export const CUR_EPHEMERAL: u8 = 3;
export const CUR_SORTER: u8 = 4;
export const CUR_HASH_AGG: u8 = 5;

// SQLite-VDBE-style Register Bytecode Opcodes (38 instructions)
export const OP_NOP: u8 = 0;
export const OP_INIT: u8 = 1;             // P2 = jump target
export const OP_HALT: u8 = 2;             // halt VM
export const OP_GOTO: u8 = 3;             // P2 = jump target
export const OP_IF: u8 = 4;               // if r[P1] != 0 jump P2
export const OP_IFNOT: u8 = 5;            // if r[P1] == 0 jump P2
export const OP_GOSUB: u8 = 6;            // r[P1] = pc+1; jump P2
export const OP_RETURN: u8 = 7;           // jump r[P1]

export const OP_NULL: u8 = 8;             // r[P1] = NULL
export const OP_INTEGER: u8 = 9;          // r[P1] = P4 (i64)
export const OP_REAL: u8 = 10;            // r[P1] = reinterpret<f64>(P4)
export const OP_COPY: u8 = 11;            // r[P2] = r[P1]

export const OP_ADD: u8 = 12;             // r[P3] = r[P1] + r[P2]
export const OP_SUB: u8 = 13;             // r[P3] = r[P1] - r[P2]
export const OP_MUL: u8 = 14;             // r[P3] = r[P1] * r[P2]
export const OP_DIV: u8 = 15;             // r[P3] = r[P1] / r[P2]
export const OP_REM: u8 = 16;             // r[P3] = r[P1] % r[P2]
export const OP_ADD_IMM: u8 = 17;         // r[P1] += P4

export const OP_EQ: u8 = 18;              // if r[P1] == r[P3] jump P2
export const OP_NE: u8 = 19;              // if r[P1] != r[P3] jump P2
export const OP_LT: u8 = 20;              // if r[P1] <  r[P3] jump P2
export const OP_LE: u8 = 21;              // if r[P1] <= r[P3] jump P2
export const OP_GT: u8 = 22;              // if r[P1] >  r[P3] jump P2
export const OP_GE: u8 = 23;              // if r[P1] >= r[P3] jump P2

export const OP_OPEN_READ: u8 = 24;       // cur[P1] = table P2
export const OP_OPEN_INDEX: u8 = 25;      // cur[P1] = index P2
export const OP_OPEN_EPHEMERAL: u8 = 26;  // cur[P1] = ephemeral set
export const OP_CLOSE: u8 = 27;           // close cur[P1]
export const OP_REWIND: u8 = 28;          // cur[P1] first; if empty jump P2
export const OP_LAST: u8 = 29;            // cur[P1] last; if empty jump P2
export const OP_NEXT: u8 = 30;            // cur[P1] next; if valid jump P2
export const OP_PREV: u8 = 31;            // cur[P1] prev; if valid jump P2
export const OP_SEEK_GE: u8 = 32;         // cur[P1] seek >= r[P3]; if none jump P2
export const OP_IDX_KEY: u8 = 33;         // r[P2] = cur[P1].idx_key
export const OP_IDX_ROWID: u8 = 34;       // r[P2] = cur[P1].idx_rowid
export const OP_SEEK_ROWID: u8 = 35;      // cur[P1] seek table rowid r[P3]; if invalid jump P2
export const OP_COLUMN: u8 = 36;          // r[P3] = cur[P1].col[P2]
export const OP_ROWID: u8 = 37;           // r[P2] = cur[P1].rowid
export const OP_INSERT_EPH: u8 = 38;      // insert key r[P2], val r[P3] into ephemeral cur[P1]
export const OP_EPH_EXISTS: u8 = 39;      // if key r[P3] NOT in eph cur[P1] jump P2

export const OP_SORTER_OPEN: u8 = 40;     // open sorter cur[P1], P2 = sort_dir (0=DESC, 1=ASC)
export const OP_SORTER_INSERT: u8 = 41;   // insert (k1=r[P2], k2=r[P2+1], v1=r[P2+2], v2=r[P2+3]) into sorter P1
export const OP_SORTER_SORT: u8 = 42;     // merge-sort sorter cur[P1]; if empty jump P2
export const OP_SORTER_DATA: u8 = 43;     // unpack current sorter row of cur[P1] into r[P2..P2+3]
export const OP_SORTER_NEXT: u8 = 44;     // advance sorter cur[P1]; if valid jump P2

export const OP_HASH_AGG_OPEN: u8 = 45;   // open hash-agg cur[P1]
export const OP_HASH_AGG_STEP: u8 = 46;   // agg cur[P1] group=r[P2], add1=r[P2+1], add2=r[P2+2], fval=r[P2+3]
export const OP_HASH_AGG_REWIND: u8 = 47; // rewind hash-agg cur[P1]; if empty jump P2
export const OP_HASH_AGG_DATA: u8 = 48;   // unpack hash-agg cur[P1] into r[P2..P2+5] (key,cnt,s1,s2,min,max)
export const OP_HASH_AGG_NEXT: u8 = 49;   // advance hash-agg cur[P1]; if valid jump P2

// Wasm 3.0 Relaxed-SIMD Vectorized Relational Opcodes
export const OP_SIMD_BATCH_FILTER: u8 = 50; // cur[P1]: test 4 rows [day in P2..P3, qty>=P5], bitmask -> r[P4]
export const OP_SIMD_SCORE_PROD: u8 = 51;   // r[P3] = relaxed-SIMD dot(prod[r[P1]].feat16, query_w[P2])
export const OP_RESULT_ROW: u8 = 52;        // emit & hash registers r[P1 .. P1+P2-1]

export const NUM_OPCODES: i32 = 53;

// Fixed capacity constants (zero dynamic heap growth across benchmark calls)
export const NUM_REGS: i32 = 64;
export const NUM_CURSORS: i32 = 16;
export const MAX_OPS: i32 = 512;
export const OP_STRIDE: usize = 24; // opcode(1)+pad(1)+p5(2)+p1(4)+p2(4)+p3(4)+p4(8)

export const NUM_CUSTOMERS: i32 = 1024;
export const NUM_PRODUCTS: i32 = 256;
export const NUM_ORDERS: i32 = 4096;

export const MAX_SORTER_ROWS: i32 = 4096;
export const MAX_EPH_SLOTS: i32 = 2048;   // power of 2 open-addressing set
export const MAX_AGG_BUCKETS: i32 = 128;  // power of 2 hash-agg table
