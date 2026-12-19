module ouch50;

import mem;

// NASDAQ OUCH 5.0 Message Types
const char MSG_ENTER    = 'O';
const char MSG_REPLACE  = 'U';
const char MSG_CANCEL   = 'X';
const char MSG_MODIFY   = 'M';
const char MSG_ACCEPTED = 'A';
const char MSG_CANCELED = 'C';
const char MSG_EXECUTED = 'E';

// Optional Appendage Tags (Tag-Length-Value style in OUCH 5.0)
const char TAG_FIRM         = 1;
const char TAG_MIN_QTY      = 2;
const char TAG_CUST_TYPE    = 3;
const char TAG_PEG_OFFSET   = 8;

struct Appendages {
    bool has_firm;
    char[4] firm;
    bool has_min_qty;
    uint min_qty;
    bool has_cust_type;
    char cust_type;
    bool has_peg_offset;
    int peg_offset;
}

struct EnterOrder {
    uint user_ref_num;
    char side;
    uint quantity;
    char[8] symbol;
    ulong price;          // fixed-point 1/10000 USD
    uint time_in_force;   // seconds or TIF code
    char display;
    char capacity;
    char intermarket_sweep;
    char cross_type;
    char[14] cl_ord_id;
    Appendages app;
}

struct ReplaceOrder {
    uint orig_user_ref_num;
    uint new_user_ref_num;
    uint quantity;
    ulong price;
    uint time_in_force;
    char display;
    char intermarket_sweep;
    char[14] cl_ord_id;
    Appendages app;
}

struct CancelOrder {
    uint user_ref_num;
    uint quantity;
}

struct ModifyOrder {
    uint user_ref_num;
    char side;
    uint quantity;
}

struct AcceptedMsg {
    ulong timestamp_ns;
    uint user_ref_num;
    char side;
    uint quantity;
    char[8] symbol;
    ulong price;
    uint time_in_force;
    char display;
    ulong order_ref_num;
    char capacity;
    char intermarket_sweep;
    char cross_type;
    char order_state;
    char[14] cl_ord_id;
}

struct ExecutedMsg {
    ulong timestamp_ns;
    uint user_ref_num;
    uint exec_qty;
    ulong exec_price;
    char liquidity_flag;
    ulong match_num;
}

struct CanceledMsg {
    ulong timestamp_ns;
    uint user_ref_num;
    uint decrement_qty;
    char reason;
}

fn uint encode_appendages(char* buf, Appendages* a) {
    uint pos = 0;
    // Appendage length placeholder (2 bytes BE) written at end
    pos += 2;
    if (a.has_firm) {
        buf[pos++] = 5; // option len (1 tag + 4 value)
        buf[pos++] = TAG_FIRM;
        for (int i = 0; i < 4; i++) buf[pos++] = a.firm[i];
    }
    if (a.has_min_qty) {
        buf[pos++] = 5;
        buf[pos++] = TAG_MIN_QTY;
        mem::put_be32(&buf[pos], a.min_qty);
        pos += 4;
    }
    if (a.has_cust_type) {
        buf[pos++] = 2;
        buf[pos++] = TAG_CUST_TYPE;
        buf[pos++] = a.cust_type;
    }
    if (a.has_peg_offset) {
        buf[pos++] = 5;
        buf[pos++] = TAG_PEG_OFFSET;
        mem::put_be32(&buf[pos], (uint)a.peg_offset);
        pos += 4;
    }
    mem::put_be16(buf, (ushort)(pos - 2));
    return pos;
}

fn uint decode_appendages(char* buf, uint avail, Appendages* a) {
    *a = {};
    if (avail < 2) return 0;
    ushort app_len = mem::get_be16(buf);
    if ((uint)app_len + 2 > avail) return 0;
    uint pos = 2;
    uint end = 2 + (uint)app_len;
    while (pos < end) {
        char opt_len = buf[pos++];
        if (opt_len < 1 || pos + (uint)opt_len > end) return 0;
        char tag = buf[pos++];
        if (tag == TAG_FIRM && opt_len == 5) {
            a.has_firm = true;
            for (uint i = 0; i < 4; i++) a.firm[i] = buf[pos + i];
        } else if (tag == TAG_MIN_QTY && opt_len == 5) {
            a.has_min_qty = true;
            a.min_qty = mem::get_be32(&buf[pos]);
        } else if (tag == TAG_CUST_TYPE && opt_len == 2) {
            a.has_cust_type = true;
            a.cust_type = buf[pos];
        } else if (tag == TAG_PEG_OFFSET && opt_len == 5) {
            a.has_peg_offset = true;
            a.peg_offset = (int)mem::get_be32(&buf[pos]);
        }
        pos += (uint)(opt_len - 1);
    }
    return end;
}

fn uint encode_enter(char* buf, EnterOrder* msg) {
    uint p = 0;
    buf[p++] = MSG_ENTER;
    mem::put_be32(&buf[p], msg.user_ref_num); p += 4;
    buf[p++] = msg.side;
    mem::put_be32(&buf[p], msg.quantity); p += 4;
    for (int i = 0; i < 8; i++) buf[p++] = msg.symbol[i];
    mem::put_be64(&buf[p], msg.price); p += 8;
    mem::put_be32(&buf[p], msg.time_in_force); p += 4;
    buf[p++] = msg.display;
    buf[p++] = msg.capacity;
    buf[p++] = msg.intermarket_sweep;
    buf[p++] = msg.cross_type;
    for (int i = 0; i < 14; i++) buf[p++] = msg.cl_ord_id[i];
    p += encode_appendages(&buf[p], &msg.app);
    return p;
}

fn uint decode_enter(char* buf, uint len, EnterOrder* msg) {
    if (len < 45 || buf[0] != MSG_ENTER) return 0;
    uint p = 1;
    msg.user_ref_num = mem::get_be32(&buf[p]); p += 4;
    msg.side = buf[p++];
    msg.quantity = mem::get_be32(&buf[p]); p += 4;
    for (int i = 0; i < 8; i++) msg.symbol[i] = buf[p++];
    msg.price = mem::get_be64(&buf[p]); p += 8;
    msg.time_in_force = mem::get_be32(&buf[p]); p += 4;
    msg.display = buf[p++];
    msg.capacity = buf[p++];
    msg.intermarket_sweep = buf[p++];
    msg.cross_type = buf[p++];
    for (int i = 0; i < 14; i++) msg.cl_ord_id[i] = buf[p++];
    uint app_consumed = decode_appendages(&buf[p], len - p, &msg.app);
    if (app_consumed == 0) return 0;
    return p + app_consumed;
}

fn uint encode_replace(char* buf, ReplaceOrder* msg) {
    uint p = 0;
    buf[p++] = MSG_REPLACE;
    mem::put_be32(&buf[p], msg.orig_user_ref_num); p += 4;
    mem::put_be32(&buf[p], msg.new_user_ref_num); p += 4;
    mem::put_be32(&buf[p], msg.quantity); p += 4;
    mem::put_be64(&buf[p], msg.price); p += 8;
    mem::put_be32(&buf[p], msg.time_in_force); p += 4;
    buf[p++] = msg.display;
    buf[p++] = msg.intermarket_sweep;
    for (int i = 0; i < 14; i++) buf[p++] = msg.cl_ord_id[i];
    p += encode_appendages(&buf[p], &msg.app);
    return p;
}

fn uint decode_replace(char* buf, uint len, ReplaceOrder* msg) {
    if (len < 43 || buf[0] != MSG_REPLACE) return 0;
    uint p = 1;
    msg.orig_user_ref_num = mem::get_be32(&buf[p]); p += 4;
    msg.new_user_ref_num = mem::get_be32(&buf[p]); p += 4;
    msg.quantity = mem::get_be32(&buf[p]); p += 4;
    msg.price = mem::get_be64(&buf[p]); p += 8;
    msg.time_in_force = mem::get_be32(&buf[p]); p += 4;
    msg.display = buf[p++];
    msg.intermarket_sweep = buf[p++];
    for (int i = 0; i < 14; i++) msg.cl_ord_id[i] = buf[p++];
    uint app_consumed = decode_appendages(&buf[p], len - p, &msg.app);
    if (app_consumed == 0) return 0;
    return p + app_consumed;
}

fn uint encode_cancel(char* buf, CancelOrder* msg) {
    buf[0] = MSG_CANCEL;
    mem::put_be32(&buf[1], msg.user_ref_num);
    mem::put_be32(&buf[5], msg.quantity);
    return 9;
}

fn uint decode_cancel(char* buf, uint len, CancelOrder* msg) {
    if (len < 9 || buf[0] != MSG_CANCEL) return 0;
    msg.user_ref_num = mem::get_be32(&buf[1]);
    msg.quantity = mem::get_be32(&buf[5]);
    return 9;
}

fn uint encode_modify(char* buf, ModifyOrder* msg) {
    buf[0] = MSG_MODIFY;
    mem::put_be32(&buf[1], msg.user_ref_num);
    buf[5] = msg.side;
    mem::put_be32(&buf[6], msg.quantity);
    return 10;
}

fn uint decode_modify(char* buf, uint len, ModifyOrder* msg) {
    if (len < 10 || buf[0] != MSG_MODIFY) return 0;
    msg.user_ref_num = mem::get_be32(&buf[1]);
    msg.side = buf[5];
    msg.quantity = mem::get_be32(&buf[6]);
    return 10;
}

fn uint encode_accepted(char* buf, AcceptedMsg* msg) {
    uint p = 0;
    buf[p++] = MSG_ACCEPTED;
    mem::put_be64(&buf[p], msg.timestamp_ns); p += 8;
    mem::put_be32(&buf[p], msg.user_ref_num); p += 4;
    buf[p++] = msg.side;
    mem::put_be32(&buf[p], msg.quantity); p += 4;
    for (int i = 0; i < 8; i++) buf[p++] = msg.symbol[i];
    mem::put_be64(&buf[p], msg.price); p += 8;
    mem::put_be32(&buf[p], msg.time_in_force); p += 4;
    buf[p++] = msg.display;
    mem::put_be64(&buf[p], msg.order_ref_num); p += 8;
    buf[p++] = msg.capacity;
    buf[p++] = msg.intermarket_sweep;
    buf[p++] = msg.cross_type;
    buf[p++] = msg.order_state;
    for (int i = 0; i < 14; i++) buf[p++] = msg.cl_ord_id[i];
    mem::put_be16(&buf[p], 0); p += 2;
    return p;
}

fn uint decode_accepted(char* buf, uint len, AcceptedMsg* msg) {
    if (len < 68 || buf[0] != MSG_ACCEPTED) return 0;
    uint p = 1;
    msg.timestamp_ns = mem::get_be64(&buf[p]); p += 8;
    msg.user_ref_num = mem::get_be32(&buf[p]); p += 4;
    msg.side = buf[p++];
    msg.quantity = mem::get_be32(&buf[p]); p += 4;
    for (int i = 0; i < 8; i++) msg.symbol[i] = buf[p++];
    msg.price = mem::get_be64(&buf[p]); p += 8;
    msg.time_in_force = mem::get_be32(&buf[p]); p += 4;
    msg.display = buf[p++];
    msg.order_ref_num = mem::get_be64(&buf[p]); p += 8;
    msg.capacity = buf[p++];
    msg.intermarket_sweep = buf[p++];
    msg.cross_type = buf[p++];
    msg.order_state = buf[p++];
    for (int i = 0; i < 14; i++) msg.cl_ord_id[i] = buf[p++];
    ushort app_len = mem::get_be16(&buf[p]); p += 2;
    return p + (uint)app_len;
}

fn uint encode_executed(char* buf, ExecutedMsg* msg) {
    uint p = 0;
    buf[p++] = MSG_EXECUTED;
    mem::put_be64(&buf[p], msg.timestamp_ns); p += 8;
    mem::put_be32(&buf[p], msg.user_ref_num); p += 4;
    mem::put_be32(&buf[p], msg.exec_qty); p += 4;
    mem::put_be64(&buf[p], msg.exec_price); p += 8;
    buf[p++] = msg.liquidity_flag;
    mem::put_be64(&buf[p], msg.match_num); p += 8;
    mem::put_be16(&buf[p], 0); p += 2;
    return p;
}

fn uint decode_executed(char* buf, uint len, ExecutedMsg* msg) {
    if (len < 36 || buf[0] != MSG_EXECUTED) return 0;
    uint p = 1;
    msg.timestamp_ns = mem::get_be64(&buf[p]); p += 8;
    msg.user_ref_num = mem::get_be32(&buf[p]); p += 4;
    msg.exec_qty = mem::get_be32(&buf[p]); p += 4;
    msg.exec_price = mem::get_be64(&buf[p]); p += 8;
    msg.liquidity_flag = buf[p++];
    msg.match_num = mem::get_be64(&buf[p]); p += 8;
    ushort app_len = mem::get_be16(&buf[p]); p += 2;
    return p + (uint)app_len;
}

fn uint encode_canceled(char* buf, CanceledMsg* msg) {
    uint p = 0;
    buf[p++] = MSG_CANCELED;
    mem::put_be64(&buf[p], msg.timestamp_ns); p += 8;
    mem::put_be32(&buf[p], msg.user_ref_num); p += 4;
    mem::put_be32(&buf[p], msg.decrement_qty); p += 4;
    buf[p++] = msg.reason;
    mem::put_be16(&buf[p], 0); p += 2;
    return p;
}

fn uint decode_canceled(char* buf, uint len, CanceledMsg* msg) {
    if (len < 20 || buf[0] != MSG_CANCELED) return 0;
    uint p = 1;
    msg.timestamp_ns = mem::get_be64(&buf[p]); p += 8;
    msg.user_ref_num = mem::get_be32(&buf[p]); p += 4;
    msg.decrement_qty = mem::get_be32(&buf[p]); p += 4;
    msg.reason = buf[p++];
    ushort app_len = mem::get_be16(&buf[p]); p += 2;
    return p + (uint)app_len;
}
