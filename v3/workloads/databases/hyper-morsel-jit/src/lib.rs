pub mod schema;
pub mod sql_plan;
pub mod hash_join;
pub mod codegen;

use bumpalo::Bump;
use xxhash_rust::xxh3::xxh3_64;

use crate::codegen::{execute_morsel_pipeline, fuse_plan};
use crate::hash_join::JoinHashTable;
use crate::schema::generate_database;
use crate::sql_plan::compile_sql_to_plan;

#[inline]
fn fnv_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let db = generate_database(2048, 8192, 32768);
    let bump = Bump::new();

    // Build hash tables for selective customer market segments
    let ht_all = JoinHashTable::build(&db.orders.orderkey, &db.orders.custkey, None);
    let ht_auto = JoinHashTable::build(
        &db.orders.orderkey,
        &db.orders.custkey,
        Some((&db.orders.mktsegment, 2)),
    );

    let queries = [
        (
            "SELECT l_returnflag, l_linestatus, SUM(l_extendedprice * (1 - l_discount)) \
             FROM lineitem WHERE l_shipdate <= 19951201 GROUP BY l_returnflag, l_linestatus",
            19930101,
            19951201,
            1,
            &ht_all,
        ),
        (
            "SELECT l_orderkey, SUM(l_extendedprice * (1 - l_discount)) \
             FROM lineitem JOIN orders ON l_orderkey = o_orderkey \
             WHERE l_shipdate >= 19930601 AND l_quantity >= 12 GROUP BY l_shipmode",
            19930601,
            19970101,
            12,
            &ht_auto,
        ),
        (
            "SELECT l_shipmode, COUNT(*), SUM(l_extendedprice * (1 - l_discount)) \
             FROM lineitem JOIN orders ON l_orderkey = o_orderkey \
             WHERE l_shipdate >= 19940101 AND l_shipdate <= 19960601 AND l_quantity >= 20 GROUP BY l_returnflag",
            19940101,
            19960601,
            20,
            &ht_all,
        ),
    ];

    let mut acc = 0x517C_C1B7_2722_0A95u64;
    acc = fnv_u64(acc, ht_all.digest());
    acc = fnv_u64(acc, ht_auto.digest());

    for (sql, d0, d1, qmin, ht) in queries {
        let (plan, meta) = compile_sql_to_plan(&bump, sql, d0, d1, qmin);
        let pipeline = fuse_plan(plan);
        let agg = execute_morsel_pipeline(&db.lineitem, ht, &pipeline);

        acc = fnv_u64(acc, meta.plan_sig);
        acc = fnv_u64(acc, agg.total_accepted as u64);
        acc = fnv_u64(acc, (agg.simd_batch_rev as u64).wrapping_mul(31));

        let mut rev_bits = [0u64; 32];
        for g in 0..32 {
            acc = fnv_u64(acc, agg.counts[g] as u64);
            // Quantize to cents for cross-engine bit-exactness across V8/Wasmtime
            let qrev = (agg.rev_sum[g] * 100.0) as u64;
            let qchg = (agg.chg_sum[g] * 100.0) as u64;
            rev_bits[g] = qrev ^ qchg;
            acc = fnv_u64(acc, qrev);
            acc = fnv_u64(acc, qchg);
        }
        let bytes = unsafe { core::slice::from_raw_parts(rev_bits.as_ptr() as *const u8, 256) };
        acc = fnv_u64(acc, xxh3_64(bytes));
    }

    acc
}
