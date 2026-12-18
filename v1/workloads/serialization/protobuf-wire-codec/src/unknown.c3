module unknown;
import mem;
import wire;

struct UnknownSpan {
    uint field_num;
    uint wire_type;
    char* raw_ptr;   // complete raw wire bytes INCLUDING tag (and EGROUP tag for groups)
    usz raw_len;
    UnknownSpan* next;
}

struct UnknownSet {
    UnknownSpan* head;
    UnknownSpan* tail;
    usz count;
    usz total_bytes;
}

fn void unknown_init(UnknownSet* set) {
    set.head = null;
    set.tail = null;
    set.count = 0;
    set.total_bytes = 0;
}

fn bool unknown_append_raw(UnknownSet* set, uint field_num, uint wire_type, char* raw_src, usz raw_len) {
    UnknownSpan* node = (UnknownSpan*)mem::arena_alloc(UnknownSpan::size, 8);
    if (node == null) return false;
    char* copy = mem::arena_copy_bytes(raw_src, raw_len);
    if (copy == null && raw_len > 0) return false;
    node.field_num = field_num;
    node.wire_type = wire_type;
    node.raw_ptr = copy;
    node.raw_len = raw_len;
    node.next = null;
    if (set.tail == null) {
        set.head = node;
        set.tail = node;
    } else {
        set.tail.next = node;
        set.tail = node;
    }
    set.count++;
    set.total_bytes += raw_len;
    return true;
}

// Captures an unknown field (starting at tag_start in r.buf) into UnknownSet.
fn bool unknown_capture(UnknownSet* set, WireReader* r, usz tag_start, uint field_num, uint wire_type, uint depth) {
    if (!wire::skip_field(r, field_num, wire_type, depth)) {
        return false;
    }
    usz raw_len = r.pos - tag_start;
    return unknown_append_raw(set, field_num, wire_type, &r.buf[tag_start], raw_len);
}

fn usz unknown_encoded_size(UnknownSet* set) {
    return set.total_bytes;
}

fn void unknown_encode(UnknownSet* set, WireWriter* w) {
    UnknownSpan* cur = set.head;
    while (cur != null) {
        wire::write_bytes(w, cur.raw_ptr, cur.raw_len);
        cur = cur.next;
    }
}

fn bool unknown_equal(UnknownSet* a, UnknownSet* b) {
    if (a.count != b.count || a.total_bytes != b.total_bytes) return false;
    UnknownSpan* pa = a.head;
    UnknownSpan* pb = b.head;
    while (pa != null && pb != null) {
        if (pa.field_num != pb.field_num || pa.wire_type != pb.wire_type || pa.raw_len != pb.raw_len) {
            return false;
        }
        if (!mem::bytes_equal(pa.raw_ptr, pb.raw_ptr, pa.raw_len)) {
            return false;
        }
        pa = pa.next;
        pb = pb.next;
    }
    return pa == null && pb == null;
}

fn ulong unknown_hash(ulong h, UnknownSet* set) {
    h = mem::fnv1a_mix_u64(h, (ulong)set.count);
    UnknownSpan* cur = set.head;
    while (cur != null) {
        h = mem::fnv1a_mix_u64(h, ((ulong)cur.field_num << 8) | (ulong)cur.wire_type);
        h = mem::fnv1a_mix_bytes(h, cur.raw_ptr, cur.raw_len);
        cur = cur.next;
    }
    return h;
}
