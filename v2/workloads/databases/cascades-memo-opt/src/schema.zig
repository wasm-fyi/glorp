const std = @import("std");

pub const ColId = u8;
pub const TableId = u8;
pub const IndexId = u8;
pub const ColSet = u64;

pub const Vec4f = @Vector(4, f32);

pub inline fn colBit(col: ColId) ColSet {
    return @as(ColSet, 1) << @intCast(col & 63);
}

pub const TableMeta = struct {
    id: TableId,
    rows: f64,
    row_width: u32,
    col_start: ColId,
    col_count: u8,
    clustered_col: ?ColId,
};

pub const ColStats = struct {
    table_id: TableId,
    ndv: f64,
    null_frac: f32,
    min_val: i32,
    max_val: i32,
    // 8 equi-depth bucket density weights (sum ~ 1.0)
    hist: [8]f32,
};

pub const IndexMeta = struct {
    id: IndexId,
    table_id: TableId,
    key_col: ColId,
    key_col2: ?ColId,
    covering_cols: ColSet,
    is_unique: bool,
    is_clustered: bool,
};

pub const PredOp = enum(u8) {
    eq,
    lt,
    le,
    gt,
    ge,
    between,
};

pub const Predicate = struct {
    col: ColId,
    op: PredOp,
    val_lo: i32,
    val_hi: i32,

    pub fn colSet(self: Predicate) ColSet {
        return colBit(self.col);
    }
};

// Column IDs across 8 TPC-H-style tables (32 total columns, fits in u64 ColSet)
pub const COL_R_REGIONKEY: ColId = 0;
pub const COL_R_NAME: ColId = 1;

pub const COL_N_NATIONKEY: ColId = 2;
pub const COL_N_REGIONKEY: ColId = 3;
pub const COL_N_NAME: ColId = 4;

pub const COL_C_CUSTKEY: ColId = 5;
pub const COL_C_NATIONKEY: ColId = 6;
pub const COL_C_MKTSEGMENT: ColId = 7;
pub const COL_C_ACCTBAL: ColId = 8;

pub const COL_O_ORDERKEY: ColId = 9;
pub const COL_O_CUSTKEY: ColId = 10;
pub const COL_O_ORDERDATE: ColId = 11;
pub const COL_O_TOTALPRICE: ColId = 12;
pub const COL_O_ORDERSTATUS: ColId = 13;

pub const COL_L_ORDERKEY: ColId = 14;
pub const COL_L_PARTKEY: ColId = 15;
pub const COL_L_SUPPKEY: ColId = 16;
pub const COL_L_LINENUMBER: ColId = 17;
pub const COL_L_SHIPDATE: ColId = 18;
pub const COL_L_EXTENDEDPRICE: ColId = 19;
pub const COL_L_DISCOUNT: ColId = 20;

pub const COL_P_PARTKEY: ColId = 21;
pub const COL_P_TYPE: ColId = 22;
pub const COL_P_SIZE: ColId = 23;
pub const COL_P_RETAILPRICE: ColId = 24;

pub const COL_S_SUPPKEY: ColId = 25;
pub const COL_S_NATIONKEY: ColId = 26;
pub const COL_S_ACCTBAL: ColId = 27;

pub const COL_PS_PARTKEY: ColId = 28;
pub const COL_PS_SUPPKEY: ColId = 29;
pub const COL_PS_AVAILQTY: ColId = 30;
pub const COL_PS_SUPPLYCOST: ColId = 31;

pub const TBL_REGION: TableId = 0;
pub const TBL_NATION: TableId = 1;
pub const TBL_CUSTOMER: TableId = 2;
pub const TBL_ORDERS: TableId = 3;
pub const TBL_LINEITEM: TableId = 4;
pub const TBL_PART: TableId = 5;
pub const TBL_SUPPLIER: TableId = 6;
pub const TBL_PARTSUPP: TableId = 7;

pub const TABLES = [_]TableMeta{
    .{ .id = TBL_REGION, .rows = 5, .row_width = 48, .col_start = 0, .col_count = 2, .clustered_col = COL_R_REGIONKEY },
    .{ .id = TBL_NATION, .rows = 25, .row_width = 56, .col_start = 2, .col_count = 3, .clustered_col = COL_N_NATIONKEY },
    .{ .id = TBL_CUSTOMER, .rows = 150_000, .row_width = 128, .col_start = 5, .col_count = 4, .clustered_col = COL_C_CUSTKEY },
    .{ .id = TBL_ORDERS, .rows = 1_500_000, .row_width = 104, .col_start = 9, .col_count = 5, .clustered_col = COL_O_ORDERKEY },
    .{ .id = TBL_LINEITEM, .rows = 6_000_000, .row_width = 112, .col_start = 14, .col_count = 7, .clustered_col = COL_L_ORDERKEY },
    .{ .id = TBL_PART, .rows = 200_000, .row_width = 96, .col_start = 21, .col_count = 4, .clustered_col = COL_P_PARTKEY },
    .{ .id = TBL_SUPPLIER, .rows = 10_000, .row_width = 112, .col_start = 25, .col_count = 3, .clustered_col = COL_S_SUPPKEY },
    .{ .id = TBL_PARTSUPP, .rows = 800_000, .row_width = 88, .col_start = 28, .col_count = 4, .clustered_col = COL_PS_PARTKEY },
};

const UNIFORM_HIST = [8]f32{ 0.125, 0.125, 0.125, 0.125, 0.125, 0.125, 0.125, 0.125 };
const SKEWED_DATE_HIST = [8]f32{ 0.06, 0.08, 0.10, 0.13, 0.15, 0.17, 0.16, 0.15 };
const SKEWED_PRICE_HIST = [8]f32{ 0.24, 0.20, 0.16, 0.13, 0.10, 0.08, 0.05, 0.04 };

pub const COLUMNS = [_]ColStats{
    // REGION
    .{ .table_id = TBL_REGION, .ndv = 5, .null_frac = 0.0, .min_val = 0, .max_val = 4, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_REGION, .ndv = 5, .null_frac = 0.0, .min_val = 0, .max_val = 4, .hist = UNIFORM_HIST },
    // NATION
    .{ .table_id = TBL_NATION, .ndv = 25, .null_frac = 0.0, .min_val = 0, .max_val = 24, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_NATION, .ndv = 5, .null_frac = 0.0, .min_val = 0, .max_val = 4, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_NATION, .ndv = 25, .null_frac = 0.0, .min_val = 0, .max_val = 24, .hist = UNIFORM_HIST },
    // CUSTOMER
    .{ .table_id = TBL_CUSTOMER, .ndv = 150_000, .null_frac = 0.0, .min_val = 1, .max_val = 150_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_CUSTOMER, .ndv = 25, .null_frac = 0.0, .min_val = 0, .max_val = 24, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_CUSTOMER, .ndv = 5, .null_frac = 0.0, .min_val = 0, .max_val = 4, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_CUSTOMER, .ndv = 120_000, .null_frac = 0.02, .min_val = -1000, .max_val = 10000, .hist = SKEWED_PRICE_HIST },
    // ORDERS
    .{ .table_id = TBL_ORDERS, .ndv = 1_500_000, .null_frac = 0.0, .min_val = 1, .max_val = 6_000_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_ORDERS, .ndv = 100_000, .null_frac = 0.0, .min_val = 1, .max_val = 150_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_ORDERS, .ndv = 2406, .null_frac = 0.0, .min_val = 199201, .max_val = 199808, .hist = SKEWED_DATE_HIST },
    .{ .table_id = TBL_ORDERS, .ndv = 900_000, .null_frac = 0.0, .min_val = 1000, .max_val = 550_000, .hist = SKEWED_PRICE_HIST },
    .{ .table_id = TBL_ORDERS, .ndv = 3, .null_frac = 0.0, .min_val = 0, .max_val = 2, .hist = UNIFORM_HIST },
    // LINEITEM
    .{ .table_id = TBL_LINEITEM, .ndv = 1_500_000, .null_frac = 0.0, .min_val = 1, .max_val = 6_000_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_LINEITEM, .ndv = 200_000, .null_frac = 0.0, .min_val = 1, .max_val = 200_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_LINEITEM, .ndv = 10_000, .null_frac = 0.0, .min_val = 1, .max_val = 10_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_LINEITEM, .ndv = 7, .null_frac = 0.0, .min_val = 1, .max_val = 7, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_LINEITEM, .ndv = 2526, .null_frac = 0.0, .min_val = 199201, .max_val = 199812, .hist = SKEWED_DATE_HIST },
    .{ .table_id = TBL_LINEITEM, .ndv = 950_000, .null_frac = 0.0, .min_val = 900, .max_val = 105_000, .hist = SKEWED_PRICE_HIST },
    .{ .table_id = TBL_LINEITEM, .ndv = 11, .null_frac = 0.0, .min_val = 0, .max_val = 10, .hist = UNIFORM_HIST },
    // PART
    .{ .table_id = TBL_PART, .ndv = 200_000, .null_frac = 0.0, .min_val = 1, .max_val = 200_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_PART, .ndv = 150, .null_frac = 0.0, .min_val = 0, .max_val = 149, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_PART, .ndv = 50, .null_frac = 0.0, .min_val = 1, .max_val = 50, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_PART, .ndv = 20_000, .null_frac = 0.0, .min_val = 900, .max_val = 2100, .hist = SKEWED_PRICE_HIST },
    // SUPPLIER
    .{ .table_id = TBL_SUPPLIER, .ndv = 10_000, .null_frac = 0.0, .min_val = 1, .max_val = 10_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_SUPPLIER, .ndv = 25, .null_frac = 0.0, .min_val = 0, .max_val = 24, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_SUPPLIER, .ndv = 9_500, .null_frac = 0.01, .min_val = -999, .max_val = 9999, .hist = SKEWED_PRICE_HIST },
    // PARTSUPP
    .{ .table_id = TBL_PARTSUPP, .ndv = 200_000, .null_frac = 0.0, .min_val = 1, .max_val = 200_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_PARTSUPP, .ndv = 10_000, .null_frac = 0.0, .min_val = 1, .max_val = 10_000, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_PARTSUPP, .ndv = 9_999, .null_frac = 0.0, .min_val = 1, .max_val = 9999, .hist = UNIFORM_HIST },
    .{ .table_id = TBL_PARTSUPP, .ndv = 100_000, .null_frac = 0.0, .min_val = 1, .max_val = 1000, .hist = SKEWED_PRICE_HIST },
};

pub const INDEXES = [_]IndexMeta{
    .{ .id = 0, .table_id = TBL_REGION, .key_col = COL_R_REGIONKEY, .key_col2 = null, .covering_cols = colBit(COL_R_REGIONKEY) | colBit(COL_R_NAME), .is_unique = true, .is_clustered = true },
    .{ .id = 1, .table_id = TBL_NATION, .key_col = COL_N_NATIONKEY, .key_col2 = null, .covering_cols = colBit(COL_N_NATIONKEY) | colBit(COL_N_REGIONKEY) | colBit(COL_N_NAME), .is_unique = true, .is_clustered = true },
    .{ .id = 2, .table_id = TBL_CUSTOMER, .key_col = COL_C_CUSTKEY, .key_col2 = null, .covering_cols = colBit(COL_C_CUSTKEY) | colBit(COL_C_NATIONKEY) | colBit(COL_C_MKTSEGMENT), .is_unique = true, .is_clustered = true },
    .{ .id = 3, .table_id = TBL_CUSTOMER, .key_col = COL_C_NATIONKEY, .key_col2 = COL_C_CUSTKEY, .covering_cols = colBit(COL_C_NATIONKEY) | colBit(COL_C_CUSTKEY), .is_unique = false, .is_clustered = false },
    .{ .id = 4, .table_id = TBL_ORDERS, .key_col = COL_O_ORDERKEY, .key_col2 = null, .covering_cols = colBit(COL_O_ORDERKEY) | colBit(COL_O_CUSTKEY) | colBit(COL_O_ORDERDATE), .is_unique = true, .is_clustered = true },
    .{ .id = 5, .table_id = TBL_ORDERS, .key_col = COL_O_CUSTKEY, .key_col2 = COL_O_ORDERDATE, .covering_cols = colBit(COL_O_CUSTKEY) | colBit(COL_O_ORDERDATE) | colBit(COL_O_ORDERKEY), .is_unique = false, .is_clustered = false },
    .{ .id = 6, .table_id = TBL_ORDERS, .key_col = COL_O_ORDERDATE, .key_col2 = COL_O_ORDERKEY, .covering_cols = colBit(COL_O_ORDERDATE) | colBit(COL_O_ORDERKEY) | colBit(COL_O_CUSTKEY), .is_unique = false, .is_clustered = false },
    .{ .id = 7, .table_id = TBL_LINEITEM, .key_col = COL_L_ORDERKEY, .key_col2 = COL_L_LINENUMBER, .covering_cols = colBit(COL_L_ORDERKEY) | colBit(COL_L_LINENUMBER) | colBit(COL_L_PARTKEY) | colBit(COL_L_SHIPDATE), .is_unique = true, .is_clustered = true },
    .{ .id = 8, .table_id = TBL_LINEITEM, .key_col = COL_L_SHIPDATE, .key_col2 = COL_L_ORDERKEY, .covering_cols = colBit(COL_L_SHIPDATE) | colBit(COL_L_ORDERKEY) | colBit(COL_L_EXTENDEDPRICE), .is_unique = false, .is_clustered = false },
    .{ .id = 9, .table_id = TBL_LINEITEM, .key_col = COL_L_PARTKEY, .key_col2 = COL_L_SUPPKEY, .covering_cols = colBit(COL_L_PARTKEY) | colBit(COL_L_SUPPKEY) | colBit(COL_L_ORDERKEY), .is_unique = false, .is_clustered = false },
    .{ .id = 10, .table_id = TBL_PART, .key_col = COL_P_PARTKEY, .key_col2 = null, .covering_cols = colBit(COL_P_PARTKEY) | colBit(COL_P_SIZE) | colBit(COL_P_TYPE), .is_unique = true, .is_clustered = true },
    .{ .id = 11, .table_id = TBL_SUPPLIER, .key_col = COL_S_SUPPKEY, .key_col2 = null, .covering_cols = colBit(COL_S_SUPPKEY) | colBit(COL_S_NATIONKEY), .is_unique = true, .is_clustered = true },
    .{ .id = 12, .table_id = TBL_PARTSUPP, .key_col = COL_PS_PARTKEY, .key_col2 = COL_PS_SUPPKEY, .covering_cols = colBit(COL_PS_PARTKEY) | colBit(COL_PS_SUPPKEY) | colBit(COL_PS_SUPPLYCOST), .is_unique = true, .is_clustered = true },
    .{ .id = 13, .table_id = TBL_PARTSUPP, .key_col = COL_PS_SUPPKEY, .key_col2 = COL_PS_PARTKEY, .covering_cols = colBit(COL_PS_SUPPKEY) | colBit(COL_PS_PARTKEY), .is_unique = false, .is_clustered = false },
};

pub fn tableCols(table_id: TableId) ColSet {
    const t = TABLES[table_id];
    var mask: ColSet = 0;
    var i: u8 = 0;
    while (i < t.col_count) : (i += 1) {
        mask |= colBit(t.col_start + i);
    }
    return mask;
}

// SIMD128 8-bucket histogram range fraction integration using two Vec4f passes
fn histogramRangeSelectivity(stats: ColStats, lo_frac: f32, hi_frac: f32) f32 {
    const lo = @max(@as(f32, 0.0), @min(@as(f32, 1.0), lo_frac));
    const hi = @max(lo, @min(@as(f32, 1.0), hi_frac));

    const starts0 = Vec4f{ 0.0, 0.125, 0.25, 0.375 };
    const ends0 = Vec4f{ 0.125, 0.25, 0.375, 0.5 };
    const starts1 = Vec4f{ 0.5, 0.625, 0.75, 0.875 };
    const ends1 = Vec4f{ 0.625, 0.75, 0.875, 1.0 };

    const lo_v: Vec4f = @splat(lo);
    const hi_v: Vec4f = @splat(hi);
    const zero_v: Vec4f = @splat(0.0);
    const inv_w: Vec4f = @splat(8.0);

    const ov0 = @max(zero_v, @min(ends0, hi_v) - @max(starts0, lo_v)) * inv_w;
    const ov1 = @max(zero_v, @min(ends1, hi_v) - @max(starts1, lo_v)) * inv_w;

    const h0 = Vec4f{ stats.hist[0], stats.hist[1], stats.hist[2], stats.hist[3] };
    const h1 = Vec4f{ stats.hist[4], stats.hist[5], stats.hist[6], stats.hist[7] };

    const total = @reduce(.Add, ov0 * h0 + ov1 * h1);
    return @max(@as(f32, 0.0005), @min(@as(f32, 1.0), total * (1.0 - stats.null_frac)));
}

pub fn estimateSelectivity(pred: Predicate) f64 {
    const st = COLUMNS[pred.col];
    const span: f32 = @floatFromInt(@max(@as(i64, 1), @as(i64, st.max_val) - @as(i64, st.min_val)));
    const f_lo: f32 = @as(f32, @floatFromInt(@as(i64, pred.val_lo) - @as(i64, st.min_val))) / span;
    const f_hi: f32 = @as(f32, @floatFromInt(@as(i64, pred.val_hi) - @as(i64, st.min_val))) / span;

    const sel: f64 = switch (pred.op) {
        .eq => @max(0.0001, (1.0 - @as(f64, st.null_frac)) / @max(1.0, st.ndv)),
        .lt, .le => @floatCast(histogramRangeSelectivity(st, 0.0, f_lo)),
        .gt, .ge => @floatCast(histogramRangeSelectivity(st, f_lo, 1.0)),
        .between => @floatCast(histogramRangeSelectivity(st, f_lo, f_hi)),
    };
    return @max(0.0001, @min(1.0, sel));
}
