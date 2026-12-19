package main

MAX_TASKS   :: 36
MAX_PREC    :: 80
MAX_HORIZON :: 320
TREE_LEAVES :: 64
TREE_NODES  :: 128

Task :: struct {
	id:     i32,
	est:    i32,
	lct:    i32,
	dur:    i32,
	demand: i32,
}

PrecEdge :: struct {
	pred: i32,
	succ: i32,
}

ThetaNode :: struct {
	sum_e: i64,
	env:   i64,
}

SchedStats :: struct {
	prec_pushes:    u32,
	tt_pushes:      u32,
	ef_pushes:      u32,
	overload_fails: u32,
	nodes:          u32,
	backtracks:     u32,
}

SchedProblem :: struct {
	id:        i32,
	n_tasks:   i32,
	n_prec:    i32,
	capacity:  i32,
	horizon:   i32,
	tasks:     [MAX_TASKS]Task,
	precs:     [MAX_PREC]PrecEdge,
}

SchedState :: struct {
	est: [MAX_TASKS]i32,
	lct: [MAX_TASKS]i32,
}

ThetaTree :: struct {
	nodes:    [TREE_NODES]ThetaNode,
	task_pos: [MAX_TASKS]i32, // task idx -> sorted leaf position
	est_ord:  [MAX_TASKS]i32, // leaf pos -> task idx sorted by est asc
	lct_ord:  [MAX_TASKS]i32, // task indices sorted by lct asc
}
