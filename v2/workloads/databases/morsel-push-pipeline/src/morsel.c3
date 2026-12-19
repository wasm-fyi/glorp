module morsel;

const uint MORSEL_SIZE = 1024;
const uint FACT_MORSELS = 24;
const uint FACT_ROWS = MORSEL_SIZE * FACT_MORSELS; // 24,576 rows
const uint DIM_CUST_ROWS = 2048;
const uint DIM_PROD_ROWS = 1024;

// Late-materialized columnar morsel view (zero tuple copies)
struct FactMorselView {
    int* order_key;
    int* cust_key;
    int* prod_key;
    int* price;
    int* qty;
    int* discount;
    int* ship_date;
    int* region;
    uint count;
}

struct SelectionVec {
    ushort[MORSEL_SIZE] idx;
    uint count;
}

struct ProbeMatches {
    ushort[MORSEL_SIZE] row_idx;
    ushort[MORSEL_SIZE] cust_slot;
    ushort[MORSEL_SIZE] prod_slot;
    long[MORSEL_SIZE] revenue;
    uint count;
}

struct FilterSpec {
    int date_lo;
    int date_hi;
    int price_lo;
    int price_hi;
    int qty_min;
    int region_mask;
}

// Evaluate compound range + region bitmask filter over a 1024-tuple morsel
// using 128-bit SIMD vectors (4x i32 lanes per step) and emit compact SelectionVec.
fn void simd_filter_morsel(FactMorselView* view, FilterSpec* spec, SelectionVec* out_sel) {
    uint n = view.count;
    uint cnt = 0;

    int[<4>] v_dlo = { spec.date_lo, spec.date_lo, spec.date_lo, spec.date_lo };
    int[<4>] v_dhi = { spec.date_hi, spec.date_hi, spec.date_hi, spec.date_hi };
    int[<4>] v_plo = { spec.price_lo, spec.price_lo, spec.price_lo, spec.price_lo };
    int[<4>] v_phi = { spec.price_hi, spec.price_hi, spec.price_hi, spec.price_hi };
    int[<4>] v_qmin = { spec.qty_min, spec.qty_min, spec.qty_min, spec.qty_min };

    uint i = 0;
    for (; i + 4 <= n; i += 4) {
        int[<4>] vd = *(int[<4>]*)&view.ship_date[i];
        int[<4>] vp = *(int[<4>]*)&view.price[i];
        int[<4>] vq = *(int[<4>]*)&view.qty[i];
        int[<4>] vr = *(int[<4>]*)&view.region[i];

        // Since dates (~2e7), prices (<5000), and qty (<100) cannot overflow i32,
        // bit 31 of ((x - lo) | (hi - x)) is 0 iff lo <= x <= hi for all 4 lanes.
        int[<4>] fail_bits = (vd - v_dlo) | (v_dhi - vd) | (vp - v_plo) | (v_phi - vp) | (vq - v_qmin);

        for (uint lane = 0; lane < 4; lane++) {
            int ok_vec = (fail_bits[lane] >= 0) ? 1 : 0;
            uint rbit = (uint)1 << ((uint)vr[lane] & 7u);
            if (ok_vec != 0 && ((uint)spec.region_mask & rbit) != 0) {
                out_sel.idx[cnt++] = (ushort)(i + lane);
            }
        }
    }
    for (; i < n; i++) {
        int d = view.ship_date[i];
        int p = view.price[i];
        int q = view.qty[i];
        int r = view.region[i];
        uint rbit = (uint)1 << ((uint)r & 7u);
        if (d >= spec.date_lo && d <= spec.date_hi &&
            p >= spec.price_lo && p <= spec.price_hi &&
            q >= spec.qty_min && ((uint)spec.region_mask & rbit) != 0) {
            out_sel.idx[cnt++] = (ushort)i;
        }
    }
    out_sel.count = cnt;
}

// Late-materialized SIMD expression evaluation over surviving selection indices:
// revenue = (price * qty) * (100 - discount) / 100
fn void simd_eval_revenue(FactMorselView* view, ProbeMatches* m) {
    uint n = m.count;
    uint i = 0;
    long[<2>] v_hundred = { 100, 100 };

    for (; i + 2 <= n; i += 2) {
        ushort r0 = m.row_idx[i];
        ushort r1 = m.row_idx[i + 1];

        long[<2>] vp = { (long)view.price[r0], (long)view.price[r1] };
        long[<2>] vq = { (long)view.qty[r0], (long)view.qty[r1] };
        long[<2>] vd = { (long)view.discount[r0], (long)view.discount[r1] };

        long[<2>] gross = vp * vq;
        long[<2>] factor = v_hundred - vd;
        long[<2>] net = (gross * factor) / v_hundred;

        m.revenue[i] = net[0];
        m.revenue[i + 1] = net[1];
    }
    for (; i < n; i++) {
        ushort r = m.row_idx[i];
        long gross = (long)view.price[r] * (long)view.qty[r];
        m.revenue[i] = (gross * (100L - (long)view.discount[r])) / 100L;
    }
}
