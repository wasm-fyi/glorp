module main;

import mem;
import ouch50;
import soupbin;
import token_map;

const uint WIRE_BUF_CAP = 65536;

char[WIRE_BUF_CAP] g_wire_buf;
char[256] g_scratch_msg;
TokenMap g_tokens;

fn ulong fnv1a64_bytes(ulong h, char* data, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (int s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn void format_cl_ord_id(char* out, uint seq) {
    const char* HEX = "0123456789ABCDEF";
    out[0] = 'O'; out[1] = 'R'; out[2] = 'D'; out[3] = '-';
    for (int i = 0; i < 8; i++) {
        out[4 + i] = HEX[(seq >> ((7 - i) * 4)) & 0xF];
    }
    out[12] = 'N'; out[13] = 'Q';
}

fn void set_symbol(char* out, uint idx) {
    const char*[8] SYMS = {
        "AAPL    ", "MSFT    ", "NVDA    ", "AMZN    ",
        "META    ", "GOOGL   ", "TSLA    ", "QQQ     "
    };
    char* s = SYMS[idx & 7];
    for (int i = 0; i < 8; i++) out[i] = s[i];
}

fn bool verify_roundtrip_invariants() {
    EnterOrder e_in = {};
    e_in.user_ref_num = 1048576;
    e_in.side = 'B';
    e_in.quantity = 500;
    set_symbol(&e_in.symbol[0], 2);
    e_in.price = 1357500; // $135.75
    e_in.time_in_force = 99999; // Day
    e_in.display = 'Y';
    e_in.capacity = 'P';
    e_in.intermarket_sweep = 'N';
    e_in.cross_type = 'N';
    format_cl_ord_id(&e_in.cl_ord_id[0], 0xABCD1234);
    e_in.app.has_firm = true;
    e_in.app.firm = { 'G', 'L', 'R', 'P' };
    e_in.app.has_min_qty = true;
    e_in.app.min_qty = 100;
    e_in.app.has_peg_offset = true;
    e_in.app.peg_offset = -250;

    uint n_enc = ouch50::encode_enter(&g_scratch_msg[0], &e_in);
    uint n_frame = soupbin::write_frame(&g_wire_buf[0], WIRE_BUF_CAP, soupbin::PKT_UNSEQ_DATA, &g_scratch_msg[0], n_enc);
    if (n_frame == 0) return false;

    SoupFrameHeader hdr;
    char* payload = null;
    uint plen = 0;
    uint consumed = soupbin::read_frame(&g_wire_buf[0], n_frame, &hdr, &payload, &plen);
    if (consumed != n_frame || hdr.pkt_type != soupbin::PKT_UNSEQ_DATA) return false;

    EnterOrder e_out;
    uint n_dec = ouch50::decode_enter(payload, plen, &e_out);
    if (n_dec != n_enc) return false;
    if (e_out.user_ref_num != e_in.user_ref_num || e_out.price != e_in.price || e_out.quantity != e_in.quantity) return false;
    if (!e_out.app.has_firm || !e_out.app.has_min_qty || e_out.app.min_qty != 100 || e_out.app.peg_offset != -250) return false;

    return true;
}

fn uint benchmark() @export("benchmark") {
    if (!verify_roundtrip_invariants()) return 0xDEAD0001;

    ulong checksum = 14695981039346656037;
    ulong rng = 0x5011_B17C_7C90_0005;

    for (uint batch = 0; batch < 16; batch++) {
        token_map::map_clear(&g_tokens);
        uint wire_pos = 0;
        uint next_ref = 1000 + batch * 500;
        ulong ts = 1700000000000000000 + (ulong)batch * 1000000000;

        // Pack a SoupBinTCP batch of Enter, Accepted, Executed, Replace, Modify, Cancel frames
        for (uint ord = 0; ord < 64; ord++) {
            rng ^= rng << 13;
            rng ^= rng >> 7;
            rng ^= rng << 17;

            uint ref_id = next_ref++;
            uint qty = 100 + (uint)((rng % 20) * 100);
            ulong px = 500000 + ((rng >> 8) % 250000);

            EnterOrder eo = {};
            eo.user_ref_num = ref_id;
            eo.side = ((ord & 1) == 0) ? 'B' : 'S';
            eo.quantity = qty;
            set_symbol(&eo.symbol[0], ord);
            eo.price = px;
            eo.time_in_force = 99999;
            eo.display = 'Y';
            eo.capacity = 'A';
            eo.intermarket_sweep = ((ord & 7) == 0) ? 'Y' : 'N';
            eo.cross_type = 'N';
            format_cl_ord_id(&eo.cl_ord_id[0], ref_id);
            eo.app.has_firm = true;
            eo.app.firm = { 'N', 'S', 'D', 'Q' };
            if ((ord & 3) == 0) {
                eo.app.has_min_qty = true;
                eo.app.min_qty = 100;
            }

            uint mlen = ouch50::encode_enter(&g_scratch_msg[0], &eo);
            wire_pos += soupbin::write_frame(&g_wire_buf[wire_pos], WIRE_BUF_CAP - wire_pos, soupbin::PKT_UNSEQ_DATA, &g_scratch_msg[0], mlen);

            // Exchange Accepted response (Sequenced Data)
            AcceptedMsg acc;
            acc.timestamp_ns = ts + (ulong)ord * 1250;
            acc.user_ref_num = ref_id;
            acc.side = eo.side;
            acc.quantity = qty;
            for (int k = 0; k < 8; k++) acc.symbol[k] = eo.symbol[k];
            acc.price = px;
            acc.time_in_force = eo.time_in_force;
            acc.display = eo.display;
            acc.order_ref_num = 900000000 + (ulong)ref_id;
            acc.capacity = eo.capacity;
            acc.intermarket_sweep = eo.intermarket_sweep;
            acc.cross_type = eo.cross_type;
            acc.order_state = 'L';
            for (int k = 0; k < 14; k++) acc.cl_ord_id[k] = eo.cl_ord_id[k];

            mlen = ouch50::encode_accepted(&g_scratch_msg[0], &acc);
            wire_pos += soupbin::write_frame(&g_wire_buf[wire_pos], WIRE_BUF_CAP - wire_pos, soupbin::PKT_SEQUENCED_DATA, &g_scratch_msg[0], mlen);

            // Partial fill on even orders
            if ((ord & 1) == 0 && qty >= 200) {
                ExecutedMsg ex;
                ex.timestamp_ns = ts + (ulong)ord * 1250 + 400;
                ex.user_ref_num = ref_id;
                ex.exec_qty = 100;
                ex.exec_price = px;
                ex.liquidity_flag = 'A';
                ex.match_num = 500000 + (ulong)ord;
                mlen = ouch50::encode_executed(&g_scratch_msg[0], &ex);
                wire_pos += soupbin::write_frame(&g_wire_buf[wire_pos], WIRE_BUF_CAP - wire_pos, soupbin::PKT_SEQUENCED_DATA, &g_scratch_msg[0], mlen);
            }

            // Replace every 3rd order
            if ((ord % 3) == 0) {
                uint rep_ref = next_ref++;
                ReplaceOrder rep = {};
                rep.orig_user_ref_num = ref_id;
                rep.new_user_ref_num = rep_ref;
                rep.quantity = qty + 100;
                rep.price = px + 250;
                rep.time_in_force = 99999;
                rep.display = 'Y';
                rep.intermarket_sweep = 'N';
                format_cl_ord_id(&rep.cl_ord_id[0], rep_ref);
                rep.app.has_cust_type = true;
                rep.app.cust_type = 'R';
                mlen = ouch50::encode_replace(&g_scratch_msg[0], &rep);
                wire_pos += soupbin::write_frame(&g_wire_buf[wire_pos], WIRE_BUF_CAP - wire_pos, soupbin::PKT_UNSEQ_DATA, &g_scratch_msg[0], mlen);
            } else if ((ord % 5) == 0) {
                ModifyOrder mod;
                mod.user_ref_num = ref_id;
                mod.side = eo.side;
                mod.quantity = qty / 2;
                mlen = ouch50::encode_modify(&g_scratch_msg[0], &mod);
                wire_pos += soupbin::write_frame(&g_wire_buf[wire_pos], WIRE_BUF_CAP - wire_pos, soupbin::PKT_UNSEQ_DATA, &g_scratch_msg[0], mlen);
            } else if ((ord % 7) == 0) {
                CancelOrder cx;
                cx.user_ref_num = ref_id;
                cx.quantity = 0;
                mlen = ouch50::encode_cancel(&g_scratch_msg[0], &cx);
                wire_pos += soupbin::write_frame(&g_wire_buf[wire_pos], WIRE_BUF_CAP - wire_pos, soupbin::PKT_UNSEQ_DATA, &g_scratch_msg[0], mlen);

                CanceledMsg cm;
                cm.timestamp_ns = ts + (ulong)ord * 1250 + 800;
                cm.user_ref_num = ref_id;
                cm.decrement_qty = qty;
                cm.reason = 'U';
                mlen = ouch50::encode_canceled(&g_scratch_msg[0], &cm);
                wire_pos += soupbin::write_frame(&g_wire_buf[wire_pos], WIRE_BUF_CAP - wire_pos, soupbin::PKT_SEQUENCED_DATA, &g_scratch_msg[0], mlen);
            }

            if ((ord & 15) == 15) {
                wire_pos += soupbin::write_frame(&g_wire_buf[wire_pos], WIRE_BUF_CAP - wire_pos, soupbin::PKT_CLIENT_HB, null, 0);
            }
        }

        // Hash wire buffer directly, then parse every frame and drive TokenMap state machine
        checksum = fnv1a64_bytes(checksum, &g_wire_buf[0], wire_pos);

        uint rpos = 0;
        ulong seq_num = 1;
        while (rpos < wire_pos) {
            SoupFrameHeader hdr;
            char* payload = null;
            uint plen = 0;
            uint c = soupbin::read_frame(&g_wire_buf[rpos], wire_pos - rpos, &hdr, &payload, &plen);
            if (c == 0) return 0xDEAD0002;
            rpos += c;

            if (hdr.pkt_type == soupbin::PKT_CLIENT_HB || hdr.pkt_type == soupbin::PKT_SERVER_HB) {
                checksum = fnv1a64_u64(checksum, (ulong)hdr.pkt_type);
                continue;
            }
            if (plen == 0) return 0xDEAD0003;

            char mtype = payload[0];
            if (mtype == ouch50::MSG_ENTER) {
                EnterOrder eo;
                if (ouch50::decode_enter(payload, plen, &eo) == 0) return 0xDEAD0010;
                TokenEntry* te = token_map::map_upsert(&g_tokens, eo.user_ref_num);
                if (te == null) return 0xDEAD0011;
                te.orig_ref_num = eo.user_ref_num;
                te.leaves_qty = eo.quantity;
                te.cum_qty = 0;
                te.price = eo.price;
                te.side = eo.side;
                te.last_seq = seq_num++;
                te.status = OrderStatus.PENDING_NEW;
                for (int k = 0; k < 14; k++) te.cl_ord_id[k] = eo.cl_ord_id[k];
            } else if (mtype == ouch50::MSG_ACCEPTED) {
                AcceptedMsg acc;
                if (ouch50::decode_accepted(payload, plen, &acc) == 0) return 0xDEAD0012;
                TokenEntry* te = token_map::map_find(&g_tokens, acc.user_ref_num);
                if (te == null) return 0xDEAD0013;
                te.status = OrderStatus.OPEN;
                te.last_seq = seq_num++;
            } else if (mtype == ouch50::MSG_EXECUTED) {
                ExecutedMsg ex;
                if (ouch50::decode_executed(payload, plen, &ex) == 0) return 0xDEAD0014;
                TokenEntry* te = token_map::map_find(&g_tokens, ex.user_ref_num);
                if (te == null) return 0xDEAD0015;
                if (ex.exec_qty >= te.leaves_qty) {
                    te.cum_qty += te.leaves_qty;
                    te.leaves_qty = 0;
                    te.status = OrderStatus.FILLED;
                } else {
                    te.cum_qty += ex.exec_qty;
                    te.leaves_qty -= ex.exec_qty;
                    te.status = OrderStatus.PARTIAL;
                }
                te.last_seq = seq_num++;
            } else if (mtype == ouch50::MSG_REPLACE) {
                ReplaceOrder rep;
                if (ouch50::decode_replace(payload, plen, &rep) == 0) return 0xDEAD0016;
                TokenEntry* orig = token_map::map_find(&g_tokens, rep.orig_user_ref_num);
                if (orig != null) {
                    orig.status = OrderStatus.REPLACED;
                }
                TokenEntry* nw = token_map::map_upsert(&g_tokens, rep.new_user_ref_num);
                if (nw == null) return 0xDEAD0017;
                nw.orig_ref_num = rep.orig_user_ref_num;
                nw.leaves_qty = rep.quantity;
                nw.price = rep.price;
                nw.status = OrderStatus.OPEN;
                nw.last_seq = seq_num++;
            } else if (mtype == ouch50::MSG_MODIFY) {
                ModifyOrder mod;
                if (ouch50::decode_modify(payload, plen, &mod) == 0) return 0xDEAD0018;
                TokenEntry* te = token_map::map_find(&g_tokens, mod.user_ref_num);
                if (te != null) {
                    te.leaves_qty = mod.quantity;
                    te.side = mod.side;
                    te.last_seq = seq_num++;
                }
            } else if (mtype == ouch50::MSG_CANCEL) {
                CancelOrder cx;
                if (ouch50::decode_cancel(payload, plen, &cx) == 0) return 0xDEAD0019;
                TokenEntry* te = token_map::map_find(&g_tokens, cx.user_ref_num);
                if (te != null) {
                    te.leaves_qty = cx.quantity;
                }
            } else if (mtype == ouch50::MSG_CANCELED) {
                CanceledMsg cm;
                if (ouch50::decode_canceled(payload, plen, &cm) == 0) return 0xDEAD0020;
                TokenEntry* te = token_map::map_find(&g_tokens, cm.user_ref_num);
                if (te != null) {
                    te.leaves_qty = 0;
                    te.status = OrderStatus.CANCELED;
                    te.last_seq = seq_num++;
                }
            }
        }

        // Fold final token map state into checksum
        checksum = fnv1a64_u64(checksum, (ulong)g_tokens.active_count);
        for (uint s = 0; s < token_map::MAP_CAP; s++) {
            if (g_tokens.slots[s].status != OrderStatus.EMPTY) {
                checksum = fnv1a64_u64(checksum, (ulong)g_tokens.slots[s].user_ref_num);
                checksum = fnv1a64_u64(checksum, (ulong)g_tokens.slots[s].leaves_qty);
                checksum = fnv1a64_u64(checksum, (ulong)g_tokens.slots[s].cum_qty);
                checksum = fnv1a64_u64(checksum, g_tokens.slots[s].price);
                checksum = fnv1a64_u64(checksum, (ulong)g_tokens.slots[s].status);
            }
        }
    }

    return (uint)(checksum ^ (checksum >> 32));
}
