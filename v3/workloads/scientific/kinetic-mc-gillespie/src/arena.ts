// Static linear-memory arena for zero-leak, 100% idempotent Gillespie SSA execution.

export const MAX_SPECIES: i32 = 64;
export const MAX_REACTIONS: i32 = 128;
export const MAX_STOC_PER_RXN: i32 = 6;
export const MAX_DEPS_PER_RXN: i32 = 16;
export const LOG_CAP: i32 = 4096;

// i32 species copy counts [MAX_SPECIES] (256 B)
export const SPECIES_PTR: usize = memory.data(256);

// f64 propensities [MAX_REACTIONS] (1024 B)
export const PROP_PTR: usize = memory.data(1024);

// f64 Fenwick tree [MAX_REACTIONS + 1] (1032 B)
export const BIT_PTR: usize = memory.data(1088);

// Stoichiometry matrix (sparse per reaction):
// STOIC_COUNT[r] = number of affected species (i32)
// STOIC_SP[r * 6 + k] = species index (i32)
// STOIC_DELTA[r * 6 + k] = copy count delta (i32)
export const STOIC_COUNT_PTR: usize = memory.data(512);
export const STOIC_SP_PTR: usize = memory.data(3072);
export const STOIC_DELTA_PTR: usize = memory.data(3072);

// Reaction rate constants & type metadata:
// RXN_KIND[r] (i32): 0=zeroth, 1=unimol, 2=bimol-diff, 3=bimol-same, 4=trimol(2X+Y)
// RXN_R0[r], RXN_R1[r] (i32): reactant species indices
// RXN_RATE[r] (f64): stochastic rate constant c_r
export const RXN_KIND_PTR: usize = memory.data(512);
export const RXN_R0_PTR: usize = memory.data(512);
export const RXN_R1_PTR: usize = memory.data(512);
export const RXN_RATE_PTR: usize = memory.data(1024);

// Dependency graph: DEP_COUNT[r] (i32), DEP_LIST[r * 16 + k] (i32)
export const DEP_COUNT_PTR: usize = memory.data(512);
export const DEP_LIST_PTR: usize = memory.data(8192);

// Reaction firing log & time-weighted species moments
export const LOG_CH_PTR: usize = memory.data(16384);
export const LOG_TIME_PTR: usize = memory.data(32768);
export const MEAN_ACC_PTR: usize = memory.data(512);
export const M2_ACC_PTR: usize = memory.data(512);
