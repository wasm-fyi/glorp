module codec;
import mem;
import wire;
import schema;
import unknown;

union FloatBits {
    float f;
    uint u;
}

union DoubleBits {
    double d;
    ulong u;
}

fn uint f32_to_bits(float f) {
    FloatBits fb;
    fb.f = f;
    return fb.u;
}

fn float bits_to_f32(uint u) {
    FloatBits fb;
    fb.u = u;
    return fb.f;
}

fn ulong f64_to_bits(double d) {
    DoubleBits db;
    db.d = d;
    return db.u;
}

fn double bits_to_f64(ulong u) {
    DoubleBits db;
    db.u = u;
    return db.d;
}

struct Value {
    ulong u64_val;      // holds all integer, bool, enum, float/double bit patterns
    char* bytes_ptr;    // for STRING / BYTES
    usz bytes_len;
    DynamicMessage* msg_val; // for MESSAGE
}

struct ValueNode {
    Value val;
    ValueNode* next;
}

struct FieldSlot {
    bool present;       // for singular fields
    Value single;       // for singular fields
    ValueNode* rep_head; // for repeated fields
    ValueNode* rep_tail;
    usz rep_count;
}

struct DynamicMessage {
    MessageDesc* desc;
    FieldSlot[schema::MAX_FIELDS_PER_MSG] slots;
    UnknownSet unknowns;
}

fn DynamicMessage* msg_new(uint desc_id) {
    DynamicMessage* m = (DynamicMessage*)mem::arena_calloc(DynamicMessage::size, 8);
    if (m == null) return null;
    m.desc = schema::get_desc(desc_id);
    unknown::unknown_init(&m.unknowns);
    return m;
}

fn void clear_other_oneof(DynamicMessage* m, int oneof_id, usz keep_idx) {
    if (oneof_id < 0) return;
    for (usz i = 0; i < m.desc.field_count; i++) {
        if (i != keep_idx && m.desc.fields[i].oneof_id == oneof_id) {
            m.slots[i].present = false;
            m.slots[i].single.u64_val = 0;
            m.slots[i].single.bytes_ptr = null;
            m.slots[i].single.bytes_len = 0;
            m.slots[i].single.msg_val = null;
        }
    }
}

fn bool msg_set_u64(DynamicMessage* m, uint field_num, ulong v) {
    int idx = schema::find_field_index(m.desc, field_num);
    if (idx < 0) return false;
    usz ui = (usz)idx;
    clear_other_oneof(m, m.desc.fields[ui].oneof_id, ui);
    m.slots[ui].present = true;
    m.slots[ui].single.u64_val = v;
    return true;
}

fn bool msg_set_bytes(DynamicMessage* m, uint field_num, char* ptr, usz len) {
    int idx = schema::find_field_index(m.desc, field_num);
    if (idx < 0) return false;
    usz ui = (usz)idx;
    clear_other_oneof(m, m.desc.fields[ui].oneof_id, ui);
    char* copy = mem::arena_copy_bytes(ptr, len);
    if (copy == null && len > 0) return false;
    m.slots[ui].present = true;
    m.slots[ui].single.bytes_ptr = copy;
    m.slots[ui].single.bytes_len = len;
    return true;
}

fn bool msg_set_submsg(DynamicMessage* m, uint field_num, DynamicMessage* sub) {
    int idx = schema::find_field_index(m.desc, field_num);
    if (idx < 0) return false;
    usz ui = (usz)idx;
    clear_other_oneof(m, m.desc.fields[ui].oneof_id, ui);
    m.slots[ui].present = true;
    m.slots[ui].single.msg_val = sub;
    return true;
}

fn bool slot_append_value(FieldSlot* slot, Value val) {
    ValueNode* node = (ValueNode*)mem::arena_alloc(ValueNode::size, 8);
    if (node == null) return false;
    node.val = val;
    node.next = null;
    if (slot.rep_tail == null) {
        slot.rep_head = node;
        slot.rep_tail = node;
    } else {
        slot.rep_tail.next = node;
        slot.rep_tail = node;
    }
    slot.rep_count++;
    return true;
}

fn bool msg_add_u64(DynamicMessage* m, uint field_num, ulong v) {
    int idx = schema::find_field_index(m.desc, field_num);
    if (idx < 0) return false;
    Value val;
    val.u64_val = v;
    val.bytes_ptr = null;
    val.bytes_len = 0;
    val.msg_val = null;
    return slot_append_value(&m.slots[(usz)idx], val);
}

fn bool msg_add_submsg(DynamicMessage* m, uint field_num, DynamicMessage* sub) {
    int idx = schema::find_field_index(m.desc, field_num);
    if (idx < 0) return false;
    Value val;
    val.u64_val = 0;
    val.bytes_ptr = null;
    val.bytes_len = 0;
    val.msg_val = sub;
    return slot_append_value(&m.slots[(usz)idx], val);
}

fn usz scalar_payload_size(uint ftype, Value* v) {
    switch (ftype) {
        case schema::FT_INT32:
            return wire::varint32_signed_size((int)(uint)v.u64_val);
        case schema::FT_INT64:
        case schema::FT_UINT64:
            return wire::varint64_size(v.u64_val);
        case schema::FT_UINT32:
        case schema::FT_ENUM:
            return wire::varint64_size(v.u64_val & 0xffffffff);
        case schema::FT_BOOL:
            return 1;
        case schema::FT_SINT32:
            return wire::varint64_size((ulong)wire::zigzag32_encode((int)(uint)v.u64_val));
        case schema::FT_SINT64:
            return wire::varint64_size(wire::zigzag64_encode((long)v.u64_val));
        case schema::FT_FIXED64:
        case schema::FT_SFIXED64:
        case schema::FT_DOUBLE:
            return 8;
        case schema::FT_FIXED32:
        case schema::FT_SFIXED32:
        case schema::FT_FLOAT:
            return 4;
        case schema::FT_STRING:
        case schema::FT_BYTES:
            return wire::varint64_size((ulong)v.bytes_len) + v.bytes_len;
        case schema::FT_MESSAGE:
            usz sub_sz = (v.msg_val != null) ? compute_message_size(v.msg_val) : 0;
            return wire::varint64_size((ulong)sub_sz) + sub_sz;
        default:
            return 0;
    }
}

fn usz compute_message_size(DynamicMessage* m) {
    usz total = 0;
    for (usz i = 0; i < m.desc.field_count; i++) {
        FieldDesc* fd = &m.desc.fields[i];
        FieldSlot* slot = &m.slots[i];
        if (fd.label == schema::FL_OPTIONAL) {
            if (!slot.present) continue;
            total += wire::tag_size(fd.number);
            total += scalar_payload_size(fd.ftype, &slot.single);
        } else if (fd.label == schema::FL_REPEATED_PACKED && schema::is_packable(fd.ftype)) {
            if (slot.rep_count == 0) continue;
            usz packed_len = 0;
            ValueNode* cur = slot.rep_head;
            while (cur != null) {
                packed_len += scalar_payload_size(fd.ftype, &cur.val);
                cur = cur.next;
            }
            total += wire::tag_size(fd.number);
            total += wire::varint64_size((ulong)packed_len);
            total += packed_len;
        } else {
            ValueNode* cur = slot.rep_head;
            while (cur != null) {
                total += wire::tag_size(fd.number);
                total += scalar_payload_size(fd.ftype, &cur.val);
                cur = cur.next;
            }
        }
    }
    total += unknown::unknown_encoded_size(&m.unknowns);
    return total;
}

fn void write_scalar_payload(WireWriter* w, uint ftype, Value* v) {
    switch (ftype) {
        case schema::FT_INT32:
            wire::write_varint32_signed(w, (int)(uint)v.u64_val);
        case schema::FT_INT64:
        case schema::FT_UINT64:
            wire::write_varint64(w, v.u64_val);
        case schema::FT_UINT32:
        case schema::FT_ENUM:
            wire::write_varint64(w, v.u64_val & 0xffffffff);
        case schema::FT_BOOL:
            wire::write_varint64(w, (v.u64_val != 0) ? 1 : 0);
        case schema::FT_SINT32:
            wire::write_varint64(w, (ulong)wire::zigzag32_encode((int)(uint)v.u64_val));
        case schema::FT_SINT64:
            wire::write_varint64(w, wire::zigzag64_encode((long)v.u64_val));
        case schema::FT_FIXED64:
        case schema::FT_SFIXED64:
        case schema::FT_DOUBLE:
            wire::write_fixed64(w, v.u64_val);
        case schema::FT_FIXED32:
        case schema::FT_SFIXED32:
        case schema::FT_FLOAT:
            wire::write_fixed32(w, (uint)v.u64_val);
        case schema::FT_STRING:
        case schema::FT_BYTES:
            wire::write_len_prefixed(w, v.bytes_ptr, v.bytes_len);
        case schema::FT_MESSAGE:
            usz sub_sz = (v.msg_val != null) ? compute_message_size(v.msg_val) : 0;
            wire::write_varint64(w, (ulong)sub_sz);
            if (v.msg_val != null) {
                encode_message_into(v.msg_val, w);
            }
        default:
            break;
    }
}

fn void encode_message_into(DynamicMessage* m, WireWriter* w) {
    for (usz i = 0; i < m.desc.field_count; i++) {
        FieldDesc* fd = &m.desc.fields[i];
        FieldSlot* slot = &m.slots[i];
        uint wt = schema::expected_wire_type(fd.ftype);

        if (fd.label == schema::FL_OPTIONAL) {
            if (!slot.present) continue;
            wire::write_tag(w, fd.number, wt);
            write_scalar_payload(w, fd.ftype, &slot.single);
        } else if (fd.label == schema::FL_REPEATED_PACKED && schema::is_packable(fd.ftype)) {
            if (slot.rep_count == 0) continue;
            usz packed_len = 0;
            ValueNode* cur = slot.rep_head;
            while (cur != null) {
                packed_len += scalar_payload_size(fd.ftype, &cur.val);
                cur = cur.next;
            }
            wire::write_tag(w, fd.number, wire::WIRE_LEN);
            wire::write_varint64(w, (ulong)packed_len);
            cur = slot.rep_head;
            while (cur != null) {
                write_scalar_payload(w, fd.ftype, &cur.val);
                cur = cur.next;
            }
        } else {
            ValueNode* cur = slot.rep_head;
            while (cur != null) {
                wire::write_tag(w, fd.number, wt);
                write_scalar_payload(w, fd.ftype, &cur.val);
                cur = cur.next;
            }
        }
    }
    unknown::unknown_encode(&m.unknowns, w);
}

fn bool encode_message(DynamicMessage* m, char* out_buf, usz out_cap, usz* out_len) {
    WireWriter w;
    wire::writer_init(&w, out_buf, out_cap);
    encode_message_into(m, &w);
    if (w.overflow) return false;
    *out_len = w.pos;
    return true;
}

fn bool read_scalar_value(WireReader* r, uint ftype, Value* out_val) {
    out_val.u64_val = 0;
    out_val.bytes_ptr = null;
    out_val.bytes_len = 0;
    out_val.msg_val = null;

    switch (ftype) {
        case schema::FT_INT32:
            ulong raw = wire::read_varint64(r);
            if (r.err) return false;
            out_val.u64_val = (ulong)(uint)raw;
            return true;
        case schema::FT_INT64:
        case schema::FT_UINT64:
            out_val.u64_val = wire::read_varint64(r);
            return !r.err;
        case schema::FT_UINT32:
        case schema::FT_ENUM:
            out_val.u64_val = wire::read_varint64(r) & 0xffffffff;
            return !r.err;
        case schema::FT_BOOL:
            out_val.u64_val = (wire::read_varint64(r) != 0) ? 1 : 0;
            return !r.err;
        case schema::FT_SINT32:
            uint u32 = (uint)wire::read_varint64(r);
            if (r.err) return false;
            out_val.u64_val = (ulong)(uint)wire::zigzag32_decode(u32);
            return true;
        case schema::FT_SINT64:
            ulong u64 = wire::read_varint64(r);
            if (r.err) return false;
            out_val.u64_val = (ulong)wire::zigzag64_decode(u64);
            return true;
        case schema::FT_FIXED64:
        case schema::FT_SFIXED64:
        case schema::FT_DOUBLE:
            out_val.u64_val = wire::read_fixed64(r);
            return !r.err;
        case schema::FT_FIXED32:
        case schema::FT_SFIXED32:
        case schema::FT_FLOAT:
            out_val.u64_val = (ulong)wire::read_fixed32(r);
            return !r.err;
        case schema::FT_STRING:
        case schema::FT_BYTES:
            char* p = null;
            usz n = 0;
            if (!wire::read_len_slice(r, &p, &n)) return false;
            char* copy = mem::arena_copy_bytes(p, n);
            if (copy == null && n > 0) return false;
            out_val.bytes_ptr = copy;
            out_val.bytes_len = n;
            return true;
        default:
            return false;
    }
}

fn bool decode_merge_depth(DynamicMessage* m, char* buf, usz len, uint depth) {
    if (depth > wire::MAX_DEPTH) return false;
    WireReader r;
    wire::reader_init(&r, buf, len);

    while (!wire::reader_eof(&r)) {
        usz tag_start = r.pos;
        uint fnum = 0;
        uint wtype = 0;
        if (!wire::read_tag(&r, &fnum, &wtype)) return false;

        int idx = schema::find_field_index(m.desc, fnum);
        if (idx < 0) {
            if (!unknown::unknown_capture(&m.unknowns, &r, tag_start, fnum, wtype, depth + 1)) {
                return false;
            }
            continue;
        }

        usz ui = (usz)idx;
        FieldDesc* fd = &m.desc.fields[ui];
        FieldSlot* slot = &m.slots[ui];
        uint exp_wt = schema::expected_wire_type(fd.ftype);

        // Packed repeated scalar (valid for BOTH REPEATED_PACKED and REPEATED per Protobuf spec!)
        if (fd.label != schema::FL_OPTIONAL && schema::is_packable(fd.ftype) && wtype == wire::WIRE_LEN) {
            char* p = null;
            usz n = 0;
            if (!wire::read_len_slice(&r, &p, &n)) return false;
            WireReader pr;
            wire::reader_init(&pr, p, n);
            while (!wire::reader_eof(&pr)) {
                Value v;
                if (!read_scalar_value(&pr, fd.ftype, &v)) return false;
                if (!slot_append_value(slot, v)) return false;
            }
            continue;
        }

        // Wire type mismatch -> preserve as unknown field per Protobuf spec
        if (wtype != exp_wt) {
            if (!unknown::unknown_capture(&m.unknowns, &r, tag_start, fnum, wtype, depth + 1)) {
                return false;
            }
            continue;
        }

        if (fd.ftype == schema::FT_MESSAGE) {
            char* p = null;
            usz n = 0;
            if (!wire::read_len_slice(&r, &p, &n)) return false;
            if (fd.label == schema::FL_OPTIONAL) {
                clear_other_oneof(m, fd.oneof_id, ui);
                DynamicMessage* sub = slot.present ? slot.single.msg_val : null;
                if (sub == null) {
                    sub = msg_new(fd.submsg_id);
                    if (sub == null) return false;
                }
                if (!decode_merge_depth(sub, p, n, depth + 1)) return false;
                slot.present = true;
                slot.single.msg_val = sub;
            } else {
                DynamicMessage* sub = msg_new(fd.submsg_id);
                if (sub == null) return false;
                if (!decode_merge_depth(sub, p, n, depth + 1)) return false;
                Value v;
                v.u64_val = 0;
                v.bytes_ptr = null;
                v.bytes_len = 0;
                v.msg_val = sub;
                if (!slot_append_value(slot, v)) return false;
            }
        } else {
            Value v;
            if (!read_scalar_value(&r, fd.ftype, &v)) return false;
            if (fd.label == schema::FL_OPTIONAL) {
                clear_other_oneof(m, fd.oneof_id, ui);
                slot.present = true;
                slot.single = v;
            } else {
                if (!slot_append_value(slot, v)) return false;
            }
        }
    }
    return !r.err;
}

fn bool decode_message(DynamicMessage* m, char* buf, usz len) {
    return decode_merge_depth(m, buf, len, 0);
}

fn bool values_equal(uint ftype, Value* a, Value* b) {
    switch (ftype) {
        case schema::FT_STRING:
        case schema::FT_BYTES:
            if (a.bytes_len != b.bytes_len) return false;
            return mem::bytes_equal(a.bytes_ptr, b.bytes_ptr, a.bytes_len);
        case schema::FT_MESSAGE:
            if (a.msg_val == null && b.msg_val == null) return true;
            if (a.msg_val == null || b.msg_val == null) return false;
            return messages_equal(a.msg_val, b.msg_val);
        default:
            return a.u64_val == b.u64_val;
    }
}

fn bool messages_equal(DynamicMessage* a, DynamicMessage* b) {
    if (a.desc.id != b.desc.id) return false;
    for (usz i = 0; i < a.desc.field_count; i++) {
        FieldDesc* fd = &a.desc.fields[i];
        FieldSlot* sa = &a.slots[i];
        FieldSlot* sb = &b.slots[i];
        if (fd.label == schema::FL_OPTIONAL) {
            if (sa.present != sb.present) return false;
            if (sa.present && !values_equal(fd.ftype, &sa.single, &sb.single)) return false;
        } else {
            if (sa.rep_count != sb.rep_count) return false;
            ValueNode* na = sa.rep_head;
            ValueNode* nb = sb.rep_head;
            while (na != null && nb != null) {
                if (!values_equal(fd.ftype, &na.val, &nb.val)) return false;
                na = na.next;
                nb = nb.next;
            }
        }
    }
    return unknown::unknown_equal(&a.unknowns, &b.unknowns);
}

fn ulong hash_value(ulong h, uint ftype, Value* v) {
    switch (ftype) {
        case schema::FT_STRING:
        case schema::FT_BYTES:
            h = mem::fnv1a_mix_u64(h, (ulong)v.bytes_len);
            return mem::fnv1a_mix_bytes(h, v.bytes_ptr, v.bytes_len);
        case schema::FT_MESSAGE:
            if (v.msg_val != null) return hash_message(h, v.msg_val);
            return mem::fnv1a_mix_u64(h, 0);
        default:
            return mem::fnv1a_mix_u64(h, v.u64_val);
    }
}

fn ulong hash_message(ulong h, DynamicMessage* m) {
    h = mem::fnv1a_mix_u64(h, (ulong)m.desc.id);
    for (usz i = 0; i < m.desc.field_count; i++) {
        FieldDesc* fd = &m.desc.fields[i];
        FieldSlot* s = &m.slots[i];
        if (fd.label == schema::FL_OPTIONAL) {
            if (!s.present) continue;
            h = mem::fnv1a_mix_u64(h, (ulong)fd.number);
            h = hash_value(h, fd.ftype, &s.single);
        } else if (s.rep_count > 0) {
            h = mem::fnv1a_mix_u64(h, ((ulong)fd.number << 16) | (ulong)s.rep_count);
            ValueNode* cur = s.rep_head;
            while (cur != null) {
                h = hash_value(h, fd.ftype, &cur.val);
                cur = cur.next;
            }
        }
    }
    return unknown::unknown_hash(h, &m.unknowns);
}
