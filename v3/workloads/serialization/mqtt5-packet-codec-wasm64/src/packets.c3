module packets;
import mem;
import vbi;
import props;

enum PacketType : char {
    RESERVED_0,
    CONNECT,
    CONNACK,
    PUBLISH,
    PUBACK,
    PUBREC,
    PUBREL,
    PUBCOMP,
    SUBSCRIBE,
    SUBACK,
    UNSUBSCRIBE,
    UNSUBACK,
    PINGREQ,
    PINGRESP,
    DISCONNECT,
}

const usz MAX_SUBS = 8;

struct SubTopic {
    Slice filter;
    char qos;
    bool no_local;
    bool retain_as_published;
    char retain_handling;
}

struct MqttPacket {
    PacketType ptype;
    // Fixed header flags
    bool dup;
    char qos;
    bool retain;

    // CONNECT fields
    bool clean_start;
    bool has_will;
    char will_qos;
    bool will_retain;
    ushort keep_alive;
    Slice client_id;
    PropertyBag will_props;
    Slice will_topic;
    Slice will_payload;
    bool has_username;
    Slice username;
    bool has_password;
    Slice password;

    // CONNACK / ACK / DISCONNECT
    bool session_present;
    char reason_code;
    ushort packet_id;

    // PUBLISH
    Slice topic;
    Slice payload;

    // SUBSCRIBE / SUBACK
    usz sub_count;
    SubTopic[MAX_SUBS] subs;
    char[MAX_SUBS] reason_codes;

    // General packet properties
    PropertyBag properties;
}

fn bool encode_packet(MqttPacket* pkt, char* out, usz cap, usz* out_len) {
    // Compute remaining length first for single-pass fixed header emission
    usz rem = 0;
    char flags = 0;

    switch (pkt.ptype) {
        case PacketType.CONNECT:
            rem = 10; // "MQTT" (6) + proto level (1) + flags (1) + keep alive (2)
            rem += props::bag_encoded_size(&pkt.properties);
            rem += 2 + pkt.client_id.len;
            if (pkt.has_will) {
                rem += props::bag_encoded_size(&pkt.will_props);
                rem += 2 + pkt.will_topic.len;
                rem += 2 + pkt.will_payload.len;
            }
            if (pkt.has_username) rem += 2 + pkt.username.len;
            if (pkt.has_password) rem += 2 + pkt.password.len;
        case PacketType.CONNACK:
            rem = 2 + props::bag_encoded_size(&pkt.properties);
        case PacketType.PUBLISH:
            if (pkt.qos > 2 || !vbi::valid_topic_name(pkt.topic)) return false;
            flags = (char)((pkt.dup ? 0x08 : 0) | ((pkt.qos & 3) << 1) | (pkt.retain ? 0x01 : 0));
            rem = 2 + pkt.topic.len;
            if (pkt.qos > 0) rem += 2;
            rem += props::bag_encoded_size(&pkt.properties);
            rem += pkt.payload.len;
        case PacketType.PUBACK:
        case PacketType.PUBREC:
        case PacketType.PUBREL:
        case PacketType.PUBCOMP:
            if (pkt.ptype == PacketType.PUBREL) flags = 0x02;
            rem = 2 + 1 + props::bag_encoded_size(&pkt.properties);
        case PacketType.SUBSCRIBE:
            flags = 0x02;
            rem = 2 + props::bag_encoded_size(&pkt.properties);
            for (usz i = 0; i < pkt.sub_count; i++) {
                if (!vbi::valid_topic_filter(pkt.subs[i].filter)) return false;
                rem += 2 + pkt.subs[i].filter.len + 1;
            }
        case PacketType.SUBACK:
            rem = 2 + props::bag_encoded_size(&pkt.properties) + pkt.sub_count;
        case PacketType.PINGREQ:
        case PacketType.PINGRESP:
            rem = 0;
        case PacketType.DISCONNECT:
            rem = 1 + props::bag_encoded_size(&pkt.properties);
        default:
            return false;
    }

    BufWriter w = { out, 0, cap, false };
    vbi::write_u8(&w, (char)(((uint)pkt.ptype << 4) | (uint)flags));
    vbi::write_vbi(&w, (uint)rem);
    usz body_start = w.pos;

    switch (pkt.ptype) {
        case PacketType.CONNECT:
            char[4] proto = { 'M', 'Q', 'T', 'T' };
            vbi::write_u16(&w, 4);
            vbi::write_bytes(&w, &proto[0], 4);
            vbi::write_u8(&w, 5); // MQTT v5.0
            char cflags = 0;
            if (pkt.clean_start) cflags |= 0x02;
            if (pkt.has_will) {
                cflags |= 0x04;
                cflags |= (char)((pkt.will_qos & 3) << 3);
                if (pkt.will_retain) cflags |= 0x20;
            }
            if (pkt.has_password) cflags |= 0x40;
            if (pkt.has_username) cflags |= 0x80;
            vbi::write_u8(&w, cflags);
            vbi::write_u16(&w, pkt.keep_alive);
            props::write_bag(&w, &pkt.properties);
            vbi::write_utf8(&w, pkt.client_id);
            if (pkt.has_will) {
                props::write_bag(&w, &pkt.will_props);
                vbi::write_utf8(&w, pkt.will_topic);
                vbi::write_bin(&w, pkt.will_payload);
            }
            if (pkt.has_username) vbi::write_utf8(&w, pkt.username);
            if (pkt.has_password) vbi::write_bin(&w, pkt.password);
        case PacketType.CONNACK:
            vbi::write_u8(&w, pkt.session_present ? 0x01 : 0x00);
            vbi::write_u8(&w, pkt.reason_code);
            props::write_bag(&w, &pkt.properties);
        case PacketType.PUBLISH:
            vbi::write_utf8(&w, pkt.topic);
            if (pkt.qos > 0) vbi::write_u16(&w, pkt.packet_id);
            props::write_bag(&w, &pkt.properties);
            vbi::write_bytes(&w, pkt.payload.ptr, pkt.payload.len);
        case PacketType.PUBACK:
        case PacketType.PUBREC:
        case PacketType.PUBREL:
        case PacketType.PUBCOMP:
            vbi::write_u16(&w, pkt.packet_id);
            vbi::write_u8(&w, pkt.reason_code);
            props::write_bag(&w, &pkt.properties);
        case PacketType.SUBSCRIBE:
            vbi::write_u16(&w, pkt.packet_id);
            props::write_bag(&w, &pkt.properties);
            for (usz i = 0; i < pkt.sub_count; i++) {
                vbi::write_utf8(&w, pkt.subs[i].filter);
                char opt = pkt.subs[i].qos & 0x03;
                if (pkt.subs[i].no_local) opt |= 0x04;
                if (pkt.subs[i].retain_as_published) opt |= 0x08;
                opt |= (char)((pkt.subs[i].retain_handling & 0x03) << 4);
                vbi::write_u8(&w, opt);
            }
        case PacketType.SUBACK:
            vbi::write_u16(&w, pkt.packet_id);
            props::write_bag(&w, &pkt.properties);
            for (usz i = 0; i < pkt.sub_count; i++) {
                vbi::write_u8(&w, pkt.reason_codes[i]);
            }
        case PacketType.PINGREQ:
        case PacketType.PINGRESP:
            break;
        case PacketType.DISCONNECT:
            vbi::write_u8(&w, pkt.reason_code);
            props::write_bag(&w, &pkt.properties);
        default:
            return false;
    }

    if (w.err || (w.pos - body_start) != rem) return false;
    *out_len = w.pos;
    return true;
}

fn bool decode_packet(BufReader* stream, MqttPacket* pkt) {
    *pkt = {};
    char hdr = vbi::read_u8(stream);
    if (stream.err) return false;

    uint raw_type = ((uint)hdr >> 4) & 0x0f;
    char flags = hdr & 0x0f;
    uint rem_len = vbi::read_vbi(stream);
    if (stream.err || stream.pos + (usz)rem_len > stream.len) return false;

    BufReader r = { &stream.data[stream.pos], 0, (usz)rem_len, false };
    stream.pos += (usz)rem_len;

    switch (raw_type) {
        case 1: pkt.ptype = PacketType.CONNECT;
        case 2: pkt.ptype = PacketType.CONNACK;
        case 3: pkt.ptype = PacketType.PUBLISH;
        case 4: pkt.ptype = PacketType.PUBACK;
        case 5: pkt.ptype = PacketType.PUBREC;
        case 6: pkt.ptype = PacketType.PUBREL;
        case 7: pkt.ptype = PacketType.PUBCOMP;
        case 8: pkt.ptype = PacketType.SUBSCRIBE;
        case 9: pkt.ptype = PacketType.SUBACK;
        case 12: pkt.ptype = PacketType.PINGREQ;
        case 13: pkt.ptype = PacketType.PINGRESP;
        case 14: pkt.ptype = PacketType.DISCONNECT;
        default: return false;
    }

    switch (pkt.ptype) {
        case PacketType.CONNECT:
            if (flags != 0) return false;
            Slice proto = vbi::read_utf8(&r);
            char level = vbi::read_u8(&r);
            char cflags = vbi::read_u8(&r);
            pkt.keep_alive = vbi::read_u16(&r);
            if (r.err || proto.len != 4 || proto.ptr[0] != 'M' || proto.ptr[1] != 'Q' ||
                proto.ptr[2] != 'T' || proto.ptr[3] != 'T' || level != 5) return false;
            if ((cflags & 0x01) != 0) return false; // reserved bit must be 0
            pkt.clean_start = (cflags & 0x02) != 0;
            pkt.has_will = (cflags & 0x04) != 0;
            pkt.will_qos = (cflags >> 3) & 0x03;
            pkt.will_retain = (cflags & 0x20) != 0;
            pkt.has_password = (cflags & 0x40) != 0;
            pkt.has_username = (cflags & 0x80) != 0;
            props::read_bag(&r, &pkt.properties);
            pkt.client_id = vbi::read_utf8(&r);
            if (pkt.has_will) {
                props::read_bag(&r, &pkt.will_props);
                pkt.will_topic = vbi::read_utf8(&r);
                pkt.will_payload = vbi::read_bin(&r);
                if (!vbi::valid_topic_name(pkt.will_topic)) return false;
            }
            if (pkt.has_username) pkt.username = vbi::read_utf8(&r);
            if (pkt.has_password) pkt.password = vbi::read_bin(&r);
        case PacketType.CONNACK:
            if (flags != 0) return false;
            char ack_flags = vbi::read_u8(&r);
            if ((ack_flags & 0xfe) != 0) return false;
            pkt.session_present = (ack_flags & 0x01) != 0;
            pkt.reason_code = vbi::read_u8(&r);
            props::read_bag(&r, &pkt.properties);
        case PacketType.PUBLISH:
            pkt.dup = (flags & 0x08) != 0;
            pkt.qos = (flags >> 1) & 0x03;
            pkt.retain = (flags & 0x01) != 0;
            if (pkt.qos > 2) return false;
            pkt.topic = vbi::read_utf8(&r);
            if (!vbi::valid_topic_name(pkt.topic)) return false;
            if (pkt.qos > 0) pkt.packet_id = vbi::read_u16(&r);
            props::read_bag(&r, &pkt.properties);
            if (r.err) return false;
            usz plen = r.len - r.pos;
            char* pcopy = mem::arena_copy(&r.data[r.pos], plen);
            if (pcopy == null) return false;
            pkt.payload = (Slice) { pcopy, plen };
            r.pos = r.len;
        case PacketType.PUBACK:
        case PacketType.PUBREC:
        case PacketType.PUBREL:
        case PacketType.PUBCOMP:
            char expected_f = (pkt.ptype == PacketType.PUBREL) ? 0x02 : 0x00;
            if (flags != expected_f) return false;
            pkt.packet_id = vbi::read_u16(&r);
            if (r.pos < r.len) {
                pkt.reason_code = vbi::read_u8(&r);
                if (r.pos < r.len) props::read_bag(&r, &pkt.properties);
            }
        case PacketType.SUBSCRIBE:
            if (flags != 0x02) return false;
            pkt.packet_id = vbi::read_u16(&r);
            props::read_bag(&r, &pkt.properties);
            while (r.pos < r.len && !r.err) {
                if (pkt.sub_count >= MAX_SUBS) return false;
                Slice filt = vbi::read_utf8(&r);
                char opt = vbi::read_u8(&r);
                if (r.err || !vbi::valid_topic_filter(filt) || (opt & 0xc0) != 0) return false;
                pkt.subs[pkt.sub_count++] = (SubTopic) {
                    filt,
                    opt & 0x03,
                    (opt & 0x04) != 0,
                    (opt & 0x08) != 0,
                    (opt >> 4) & 0x03
                };
            }
        case PacketType.SUBACK:
            if (flags != 0) return false;
            pkt.packet_id = vbi::read_u16(&r);
            props::read_bag(&r, &pkt.properties);
            while (r.pos < r.len && !r.err) {
                if (pkt.sub_count >= MAX_SUBS) return false;
                pkt.reason_codes[pkt.sub_count++] = vbi::read_u8(&r);
            }
        case PacketType.PINGREQ:
        case PacketType.PINGRESP:
            if (flags != 0 || r.len != 0) return false;
        case PacketType.DISCONNECT:
            if (flags != 0) return false;
            if (r.pos < r.len) {
                pkt.reason_code = vbi::read_u8(&r);
                if (r.pos < r.len) props::read_bag(&r, &pkt.properties);
            }
        default:
            return false;
    }

    return !r.err && r.pos == r.len;
}

fn bool packets_equal(MqttPacket* a, MqttPacket* b) {
    if (a.ptype != b.ptype || a.dup != b.dup || a.qos != b.qos || a.retain != b.retain) return false;
    if (!props::bags_equal(&a.properties, &b.properties)) return false;
    switch (a.ptype) {
        case PacketType.CONNECT:
            if (a.clean_start != b.clean_start || a.has_will != b.has_will ||
                a.will_qos != b.will_qos || a.will_retain != b.will_retain ||
                a.keep_alive != b.keep_alive || a.has_username != b.has_username ||
                a.has_password != b.has_password) return false;
            if (!vbi::slice_eq(a.client_id, b.client_id)) return false;
            if (a.has_will) {
                if (!props::bags_equal(&a.will_props, &b.will_props)) return false;
                if (!vbi::slice_eq(a.will_topic, b.will_topic)) return false;
                if (!vbi::slice_eq(a.will_payload, b.will_payload)) return false;
            }
            if (a.has_username && !vbi::slice_eq(a.username, b.username)) return false;
            if (a.has_password && !vbi::slice_eq(a.password, b.password)) return false;
        case PacketType.CONNACK:
            if (a.session_present != b.session_present || a.reason_code != b.reason_code) return false;
        case PacketType.PUBLISH:
            if (!vbi::slice_eq(a.topic, b.topic) || !vbi::slice_eq(a.payload, b.payload)) return false;
            if (a.qos > 0 && a.packet_id != b.packet_id) return false;
        case PacketType.PUBACK:
        case PacketType.PUBREC:
        case PacketType.PUBREL:
        case PacketType.PUBCOMP:
            if (a.packet_id != b.packet_id || a.reason_code != b.reason_code) return false;
        case PacketType.SUBSCRIBE:
            if (a.packet_id != b.packet_id || a.sub_count != b.sub_count) return false;
            for (usz i = 0; i < a.sub_count; i++) {
                if (!vbi::slice_eq(a.subs[i].filter, b.subs[i].filter)) return false;
                if (a.subs[i].qos != b.subs[i].qos || a.subs[i].no_local != b.subs[i].no_local ||
                    a.subs[i].retain_as_published != b.subs[i].retain_as_published ||
                    a.subs[i].retain_handling != b.subs[i].retain_handling) return false;
            }
        case PacketType.SUBACK:
            if (a.packet_id != b.packet_id || a.sub_count != b.sub_count) return false;
            for (usz i = 0; i < a.sub_count; i++) {
                if (a.reason_codes[i] != b.reason_codes[i]) return false;
            }
        case PacketType.DISCONNECT:
            if (a.reason_code != b.reason_code) return false;
        default:
            break;
    }
    return true;
}
