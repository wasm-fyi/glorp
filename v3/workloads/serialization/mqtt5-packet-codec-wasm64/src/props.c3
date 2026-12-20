module props;
import vbi;

const usz MAX_PROPS = 16;

enum PropKind : char {
    NONE,
    BYTE,
    U16,
    U32,
    VBI,
    BIN,
    UTF8,
    PAIR,
}

// MQTT 5.0 property identifiers (section 2.2.2.2)
const char PROP_PAYLOAD_FORMAT      = 0x01; // Byte
const char PROP_MSG_EXPIRY          = 0x02; // U32
const char PROP_CONTENT_TYPE        = 0x03; // UTF8
const char PROP_RESPONSE_TOPIC      = 0x08; // UTF8
const char PROP_CORRELATION_DATA    = 0x09; // BIN
const char PROP_SUB_ID              = 0x0b; // VBI (repeatable)
const char PROP_SESSION_EXPIRY      = 0x11; // U32
const char PROP_ASSIGNED_CLIENT_ID  = 0x12; // UTF8
const char PROP_SERVER_KEEP_ALIVE   = 0x13; // U16
const char PROP_AUTH_METHOD         = 0x15; // UTF8
const char PROP_AUTH_DATA           = 0x16; // BIN
const char PROP_REQ_PROBLEM_INFO    = 0x17; // Byte
const char PROP_WILL_DELAY          = 0x18; // U32
const char PROP_REQ_RESP_INFO       = 0x19; // Byte
const char PROP_RESP_INFO           = 0x1a; // UTF8
const char PROP_SERVER_REF          = 0x1c; // UTF8
const char PROP_REASON_STRING       = 0x1f; // UTF8
const char PROP_RECEIVE_MAX         = 0x21; // U16
const char PROP_TOPIC_ALIAS_MAX     = 0x22; // U16
const char PROP_TOPIC_ALIAS         = 0x23; // U16
const char PROP_MAX_QOS             = 0x24; // Byte
const char PROP_RETAIN_AVAIL        = 0x25; // Byte
const char PROP_USER_PROPERTY       = 0x26; // UTF8 Pair (repeatable)
const char PROP_MAX_PACKET_SIZE     = 0x27; // U32
const char PROP_WILDCARD_SUB_AVAIL  = 0x28; // Byte
const char PROP_SUB_ID_AVAIL        = 0x29; // Byte
const char PROP_SHARED_SUB_AVAIL    = 0x2a; // Byte

struct Property {
    char id;
    PropKind kind;
    uint num_val;
    Slice s1;
    Slice s2;
}

struct PropertyBag {
    Property[MAX_PROPS] items;
    usz count;
}

fn PropKind lookup_prop_kind(char id) {
    switch (id) {
        case PROP_PAYLOAD_FORMAT:
        case PROP_REQ_PROBLEM_INFO:
        case PROP_REQ_RESP_INFO:
        case PROP_MAX_QOS:
        case PROP_RETAIN_AVAIL:
        case PROP_WILDCARD_SUB_AVAIL:
        case PROP_SUB_ID_AVAIL:
        case PROP_SHARED_SUB_AVAIL:
            return PropKind.BYTE;
        case PROP_SERVER_KEEP_ALIVE:
        case PROP_RECEIVE_MAX:
        case PROP_TOPIC_ALIAS_MAX:
        case PROP_TOPIC_ALIAS:
            return PropKind.U16;
        case PROP_MSG_EXPIRY:
        case PROP_SESSION_EXPIRY:
        case PROP_WILL_DELAY:
        case PROP_MAX_PACKET_SIZE:
            return PropKind.U32;
        case PROP_SUB_ID:
            return PropKind.VBI;
        case PROP_CORRELATION_DATA:
        case PROP_AUTH_DATA:
            return PropKind.BIN;
        case PROP_CONTENT_TYPE:
        case PROP_RESPONSE_TOPIC:
        case PROP_ASSIGNED_CLIENT_ID:
        case PROP_AUTH_METHOD:
        case PROP_RESP_INFO:
        case PROP_SERVER_REF:
        case PROP_REASON_STRING:
            return PropKind.UTF8;
        case PROP_USER_PROPERTY:
            return PropKind.PAIR;
        default:
            return PropKind.NONE;
    }
}

fn bool bag_add(PropertyBag* bag, char id, uint num, Slice s1, Slice s2) {
    if (bag.count >= MAX_PROPS) return false;
    PropKind k = lookup_prop_kind(id);
    if (k == PropKind.NONE) return false;
    bag.items[bag.count++] = (Property) { id, k, num, s1, s2 };
    return true;
}

fn usz prop_encoded_size(Property* p) {
    switch (p.kind) {
        case PropKind.BYTE: return 1 + 1;
        case PropKind.U16:  return 1 + 2;
        case PropKind.U32:  return 1 + 4;
        case PropKind.VBI:  return 1 + vbi::vbi_size(p.num_val);
        case PropKind.BIN:
        case PropKind.UTF8: return 1 + 2 + p.s1.len;
        case PropKind.PAIR: return 1 + 2 + p.s1.len + 2 + p.s2.len;
        default: return 0;
    }
}

fn usz bag_payload_size(PropertyBag* bag) {
    usz total = 0;
    for (usz i = 0; i < bag.count; i++) {
        total += prop_encoded_size(&bag.items[i]);
    }
    return total;
}

fn usz bag_encoded_size(PropertyBag* bag) {
    usz body = bag_payload_size(bag);
    return vbi::vbi_size((uint)body) + body;
}

fn void write_bag(BufWriter* w, PropertyBag* bag) {
    usz body = bag_payload_size(bag);
    vbi::write_vbi(w, (uint)body);
    for (usz i = 0; i < bag.count; i++) {
        Property* p = &bag.items[i];
        vbi::write_u8(w, p.id);
        switch (p.kind) {
            case PropKind.BYTE: vbi::write_u8(w, (char)p.num_val);
            case PropKind.U16:  vbi::write_u16(w, (ushort)p.num_val);
            case PropKind.U32:  vbi::write_u32(w, p.num_val);
            case PropKind.VBI:  vbi::write_vbi(w, p.num_val);
            case PropKind.BIN:  vbi::write_bin(w, p.s1);
            case PropKind.UTF8: vbi::write_utf8(w, p.s1);
            case PropKind.PAIR:
                vbi::write_utf8(w, p.s1);
                vbi::write_utf8(w, p.s2);
            default: w.err = true;
        }
    }
}

fn void read_bag(BufReader* r, PropertyBag* bag) {
    bag.count = 0;
    uint prop_len = vbi::read_vbi(r);
    if (r.err || r.pos + (usz)prop_len > r.len) {
        r.err = true;
        return;
    }
    usz end_pos = r.pos + (usz)prop_len;
    ulong seen_mask = 0;
    while (r.pos < end_pos) {
        char id = vbi::read_u8(r);
        PropKind k = lookup_prop_kind(id);
        if (k == PropKind.NONE || r.err) { r.err = true; return; }
        // Only User Property (0x26) and Subscription Identifier (0x0B) are repeatable in MQTT 5.0
        if (id != PROP_USER_PROPERTY && id != PROP_SUB_ID && (uint)id < 64) {
            ulong bit = (ulong)1 << (uint)id;
            if ((seen_mask & bit) != 0) { r.err = true; return; }
            seen_mask |= bit;
        }
        uint num = 0;
        Slice s1 = { null, 0 };
        Slice s2 = { null, 0 };
        switch (k) {
            case PropKind.BYTE: num = (uint)(char)vbi::read_u8(r);
            case PropKind.U16:  num = (uint)vbi::read_u16(r);
            case PropKind.U32:  num = vbi::read_u32(r);
            case PropKind.VBI:  num = vbi::read_vbi(r);
            case PropKind.BIN:  s1 = vbi::read_bin(r);
            case PropKind.UTF8: s1 = vbi::read_utf8(r);
            case PropKind.PAIR:
                s1 = vbi::read_utf8(r);
                s2 = vbi::read_utf8(r);
            default: r.err = true;
        }
        if (r.err || !bag_add(bag, id, num, s1, s2)) {
            r.err = true;
            return;
        }
    }
    if (r.pos != end_pos) r.err = true;
}

fn bool bags_equal(PropertyBag* a, PropertyBag* b) {
    if (a.count != b.count) return false;
    for (usz i = 0; i < a.count; i++) {
        Property* pa = &a.items[i];
        Property* pb = &b.items[i];
        if (pa.id != pb.id || pa.kind != pb.kind || pa.num_val != pb.num_val) return false;
        if (!vbi::slice_eq(pa.s1, pb.s1) || !vbi::slice_eq(pa.s2, pb.s2)) return false;
    }
    return true;
}
