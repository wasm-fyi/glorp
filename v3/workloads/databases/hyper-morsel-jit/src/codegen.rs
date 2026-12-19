// HyPer Produce/Consume Operator Fusion -> Tail-Call Continuation Pipeline + Relaxed-SIMD

use core::arch::wasm32::*;
use smallvec::SmallVec;

use crate::hash_join::JoinHashTable;
use crate::schema::{LineitemColumns, MORSEL_SIZE};
use crate::sql_plan::LogicalOp;

#[repr(C)]
pub struct TupleFrame {
    pub orderkey: i64,
    pub custkey: i64,
    pub shipdate: i32,
    pub qty: i32,
    pub ext_price: f32,
    pub discount: f32,
    pub tax: f32,
    pub group_key: u32,
    pub revenue: f32,
    pub charge: f32,
    pub passed: i32,
    pub _pad: i32,
}

#[repr(C)]
pub struct PipelineCtx {
    pub ops_ptr: *const u32,
    pub min_shipdate: i32,
    pub max_shipdate: i32,
    pub min_qty: i32,
    pub ht_keys_ptr: *const i64,
    pub ht_vals_ptr: *const i64,
    pub ht_mask: u32,
    pub agg_counts_ptr: *mut u32,
    pub agg_rev_ptr: *mut f64,
    pub agg_chg_ptr: *mut f64,
    pub accepted_rows: i32,
}

#[link(wasm_import_module = "morsel_rt")]
extern "C" {
    fn exec_pipeline_row(ctx: *mut PipelineCtx, frame: *mut TupleFrame) -> u64;
}

pub const OP_HALT: u32 = 0;
pub const OP_FILTER_DATE: u32 = 1;
pub const OP_FILTER_QTY: u32 = 2;
pub const OP_PROBE_HT: u32 = 3;
pub const OP_EVAL_DISC_TAX: u32 = 4;
pub const OP_AGG_FOLD: u32 = 5;

pub struct FusedPipeline {
    pub ops: SmallVec<[u32; 8]>,
    pub min_date: i32,
    pub max_date: i32,
    pub min_qty: i32,
    pub use_join: bool,
}

// HyPer-style recursive produce/consume traversal emitting linear fused pipeline stages
fn produce<'a>(op: &LogicalOp<'a>, out: &mut FusedPipeline) {
    match op {
        LogicalOp::Scan { .. } => {}
        LogicalOp::Filter { input, min_date, max_date, min_qty } => {
            produce(input, out);
            out.min_date = *min_date;
            out.max_date = *max_date;
            out.min_qty = *min_qty;
            out.ops.push(OP_FILTER_DATE);
            if *min_qty > 0 {
                out.ops.push(OP_FILTER_QTY);
            }
        }
        LogicalOp::HashJoin { probe, .. } => {
            produce(probe, out);
            out.use_join = true;
            out.ops.push(OP_PROBE_HT);
        }
        LogicalOp::HashAgg { input, .. } => {
            produce(input, out);
            out.ops.push(OP_EVAL_DISC_TAX);
            out.ops.push(OP_AGG_FOLD);
        }
    }
}

pub fn fuse_plan<'a>(plan: &LogicalOp<'a>) -> FusedPipeline {
    let mut fp = FusedPipeline {
        ops: SmallVec::new(),
        min_date: 0,
        max_date: i32::MAX,
        min_qty: 0,
        use_join: false,
    };
    produce(plan, &mut fp);
    if !fp.ops.contains(&OP_EVAL_DISC_TAX) {
        fp.ops.push(OP_EVAL_DISC_TAX);
        fp.ops.push(OP_AGG_FOLD);
    }
    fp.ops.push(OP_HALT);
    fp
}

pub struct AggBuckets {
    pub counts: [u32; 32],
    pub rev_sum: [f64; 32],
    pub chg_sum: [f64; 32],
    pub simd_batch_rev: f32,
    pub total_accepted: i32,
}

impl AggBuckets {
    pub fn new() -> Self {
        Self {
            counts: [0; 32],
            rev_sum: [0.0; 32],
            chg_sum: [0.0; 32],
            simd_batch_rev: 0.0,
            total_accepted: 0,
        }
    }
}

// Vectorized relaxed-SIMD pre-filter bitmask for a 1024-row morsel
#[inline]
fn simd_morsel_filter_mask(
    shipdates: &[i32],
    qtys: &[i32],
    prices: &[f32],
    discounts: &[f32],
    min_d: i32,
    max_d: i32,
    min_q: i32,
    pass_buf: &mut [u8; MORSEL_SIZE],
) -> (usize, f32) {
    let n = shipdates.len();
    let vmin_d = i32x4_splat(min_d);
    let vmax_d = i32x4_splat(max_d);
    let vmin_q = i32x4_splat(min_q);
    let v_zero_f = f32x4_splat(0.0);
    let mut v_rev_acc = f32x4_splat(0.0);
    let mut n_pass = 0usize;

    let mut i = 0usize;
    while i + 4 <= n {
        unsafe {
            let sd = v128_load(shipdates.as_ptr().add(i) as *const v128);
            let qt = v128_load(qtys.as_ptr().add(i) as *const v128);
            let pr = v128_load(prices.as_ptr().add(i) as *const v128);
            let dc = v128_load(discounts.as_ptr().add(i) as *const v128);

            let c1 = i32x4_ge(sd, vmin_d);
            let c2 = i32x4_le(sd, vmax_d);
            let c3 = i32x4_ge(qt, vmin_q);
            let mask = v128_and(v128_and(c1, c2), c3);

            // Compute revenue = pr * (1 - dc) using relaxed FMA: (-pr * dc + pr)
            let neg_pr = f32x4_neg(pr);
            let rev = f32x4_relaxed_madd(neg_pr, dc, pr);
            let masked_rev = i32x4_relaxed_laneselect(rev, v_zero_f, mask);
            v_rev_acc = f32x4_add(v_rev_acc, masked_rev);

            let bm = i32x4_bitmask(mask);
            for lane in 0..4 {
                let ok = ((bm >> lane) & 1) as u8;
                pass_buf[i + lane] = ok;
                n_pass += ok as usize;
            }
        }
        i += 4;
    }
    while i < n {
        let ok = (shipdates[i] >= min_d && shipdates[i] <= max_d && qtys[i] >= min_q) as u8;
        pass_buf[i] = ok;
        n_pass += ok as usize;
        i += 1;
    }

    let sum_lanes = f32x4_extract_lane::<0>(v_rev_acc)
        + f32x4_extract_lane::<1>(v_rev_acc)
        + f32x4_extract_lane::<2>(v_rev_acc)
        + f32x4_extract_lane::<3>(v_rev_acc);
    (n_pass, sum_lanes)
}

pub fn execute_morsel_pipeline(
    li: &LineitemColumns,
    ht: &JoinHashTable,
    pipeline: &FusedPipeline,
) -> AggBuckets {
    let mut agg = AggBuckets::new();
    let mut ctx = PipelineCtx {
        ops_ptr: pipeline.ops.as_ptr(),
        min_shipdate: pipeline.min_date,
        max_shipdate: pipeline.max_date,
        min_qty: pipeline.min_qty,
        ht_keys_ptr: ht.keys.as_ptr(),
        ht_vals_ptr: ht.vals.as_ptr(),
        ht_mask: ht.mask,
        agg_counts_ptr: agg.counts.as_mut_ptr(),
        agg_rev_ptr: agg.rev_sum.as_mut_ptr(),
        agg_chg_ptr: agg.chg_sum.as_mut_ptr(),
        accepted_rows: 0,
    };

    let mut frame = TupleFrame {
        orderkey: 0,
        custkey: 0,
        shipdate: 0,
        qty: 0,
        ext_price: 0.0,
        discount: 0.0,
        tax: 0.0,
        group_key: 0,
        revenue: 0.0,
        charge: 0.0,
        passed: 0,
        _pad: 0,
    };

    let total = li.orderkey.len();
    let mut pass_buf = [0u8; MORSEL_SIZE];
    let mut base = 0usize;

    while base < total {
        let end = (base + MORSEL_SIZE).min(total);
        let len = end - base;

        let (_, batch_rev) = simd_morsel_filter_mask(
            &li.shipdate[base..end],
            &li.quantity[base..end],
            &li.ext_price[base..end],
            &li.discount[base..end],
            pipeline.min_date,
            pipeline.max_date,
            pipeline.min_qty,
            &mut pass_buf,
        );
        agg.simd_batch_rev += batch_rev;

        for j in 0..len {
            if pass_buf[j] == 0 {
                continue;
            }
            let idx = base + j;
            frame.orderkey = li.orderkey[idx];
            frame.custkey = 0;
            frame.shipdate = li.shipdate[idx];
            frame.qty = li.quantity[idx];
            frame.ext_price = li.ext_price[idx];
            frame.discount = li.discount[idx];
            frame.tax = li.tax[idx];
            frame.group_key = ((li.return_flag[idx] as u32) << 3)
                | ((li.line_status[idx] as u32) << 2)
                | ((li.ship_mode[idx] as u32) & 3);
            unsafe {
                exec_pipeline_row(&mut ctx, &mut frame);
            }
        }
        base = end;
    }

    agg.total_accepted = ctx.accepted_rows;
    agg
}
