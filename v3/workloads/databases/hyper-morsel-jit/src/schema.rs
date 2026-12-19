// Columnar Morsel Storage (TPC-H Lineitem, Orders, Customer)

pub const MORSEL_SIZE: usize = 1024;

pub struct LineitemColumns {
    pub orderkey: Vec<i64>,
    pub partkey: Vec<i32>,
    pub suppkey: Vec<i32>,
    pub shipdate: Vec<i32>,
    pub quantity: Vec<i32>,
    pub ext_price: Vec<f32>,
    pub discount: Vec<f32>,
    pub tax: Vec<f32>,
    pub return_flag: Vec<u8>,
    pub line_status: Vec<u8>,
    pub ship_mode: Vec<u8>,
}

pub struct OrdersColumns {
    pub orderkey: Vec<i64>,
    pub custkey: Vec<i64>,
    pub orderdate: Vec<i32>,
    pub shippriority: Vec<u8>,
    pub mktsegment: Vec<u8>,
}

pub struct CustomerColumns {
    pub custkey: Vec<i64>,
    pub mktsegment: Vec<u8>,
    pub nationkey: Vec<u8>,
    pub acctbal: Vec<f32>,
}

pub struct Database {
    pub lineitem: LineitemColumns,
    pub orders: OrdersColumns,
    pub customer: CustomerColumns,
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

pub fn generate_database(n_cust: usize, n_orders: usize, n_lines: usize) -> Database {
    let mut rng = 0x2026_1218_7788_99AAu64;

    let mut c_key = Vec::with_capacity(n_cust);
    let mut c_seg = Vec::with_capacity(n_cust);
    let mut c_nat = Vec::with_capacity(n_cust);
    let mut c_bal = Vec::with_capacity(n_cust);
    for i in 0..n_cust {
        let r = splitmix64(&mut rng);
        c_key.push((i as i64) + 1);
        c_seg.push((r % 5) as u8);
        c_nat.push(((r >> 8) % 25) as u8);
        c_bal.push((((r >> 16) % 9000) as f32) * 0.5 + 100.0);
    }

    let mut o_key = Vec::with_capacity(n_orders);
    let mut o_ckey = Vec::with_capacity(n_orders);
    let mut o_date = Vec::with_capacity(n_orders);
    let mut o_prio = Vec::with_capacity(n_orders);
    let mut o_seg = Vec::with_capacity(n_orders);
    for i in 0..n_orders {
        let r = splitmix64(&mut rng);
        let ck = ((r % n_cust as u64) as usize) + 1;
        o_key.push(((i as i64) * 4) + 1);
        o_ckey.push(ck as i64);
        o_date.push(19920101 + ((r >> 12) % 600) as i32);
        o_prio.push(((r >> 24) & 3) as u8);
        o_seg.push(c_seg[ck - 1]);
    }

    let mut l_okey = Vec::with_capacity(n_lines);
    let mut l_pkey = Vec::with_capacity(n_lines);
    let mut l_skey = Vec::with_capacity(n_lines);
    let mut l_sdate = Vec::with_capacity(n_lines);
    let mut l_qty = Vec::with_capacity(n_lines);
    let mut l_price = Vec::with_capacity(n_lines);
    let mut l_disc = Vec::with_capacity(n_lines);
    let mut l_tax = Vec::with_capacity(n_lines);
    let mut l_rf = Vec::with_capacity(n_lines);
    let mut l_ls = Vec::with_capacity(n_lines);
    let mut l_sm = Vec::with_capacity(n_lines);

    for i in 0..n_lines {
        let r = splitmix64(&mut rng);
        let oi = (i * 7 + (r as usize & 15)) % n_orders;
        let qty = ((r >> 4) % 50) as i32 + 1;
        let unit = (((r >> 12) % 1000) as f32) * 0.25 + 10.0;
        l_okey.push(o_key[oi]);
        l_pkey.push((((r >> 20) % 4096) as i32) + 1);
        l_skey.push((((r >> 32) % 256) as i32) + 1);
        l_sdate.push(19930101 + ((r >> 40) % 1200) as i32);
        l_qty.push(qty);
        l_price.push(unit * (qty as f32));
        l_disc.push((((r >> 50) % 11) as f32) * 0.01);
        l_tax.push((((r >> 56) % 9) as f32) * 0.01);
        l_rf.push(((r >> 2) % 3) as u8);
        l_ls.push(((r >> 3) & 1) as u8);
        l_sm.push(((r >> 7) % 7) as u8);
    }

    Database {
        lineitem: LineitemColumns {
            orderkey: l_okey,
            partkey: l_pkey,
            suppkey: l_skey,
            shipdate: l_sdate,
            quantity: l_qty,
            ext_price: l_price,
            discount: l_disc,
            tax: l_tax,
            return_flag: l_rf,
            line_status: l_ls,
            ship_mode: l_sm,
        },
        orders: OrdersColumns {
            orderkey: o_key,
            custkey: o_ckey,
            orderdate: o_date,
            shippriority: o_prio,
            mktsegment: o_seg,
        },
        customer: CustomerColumns {
            custkey: c_key,
            mktsegment: c_seg,
            nationkey: c_nat,
            acctbal: c_bal,
        },
    }
}
