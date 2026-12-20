module main;
import mem;
import vbi;
import props;
import packets;

const usz WIRE_CAP = 65536;
char[WIRE_CAP] g_wire_a;
char[WIRE_CAP] g_wire_b;

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn Slice make_ascii(ulong* rng, usz min_len, usz max_len, bool slash_topic) {
    usz len = min_len + (usz)(splitmix64(rng) % (ulong)(max_len - min_len + 1));
    char* buf = (char*)mem::arena_alloc(len, 1);
    for (usz i = 0; i < len; i++) {
        if (slash_topic && i > 0 && i + 1 < len && (i % 7 == 0) && buf[i - 1] != '/') {
            buf[i] = '/';
        } else {
            uint v = (uint)(splitmix64(rng) % 36);
            buf[i] = v < 26 ? (char)('a' + v) : (char)('0' + (v - 26));
        }
    }
    return (Slice) { buf, len };
}

fn Slice make_bytes(ulong* rng, usz len) {
    char* buf = (char*)mem::arena_alloc(len, 1);
    for (usz i = 0; i < len; i++) {
        buf[i] = (char)(splitmix64(rng) >> 24);
    }
    return (Slice) { buf, len };
}

fn Slice str_lit(char* s, usz len) {
    return (Slice) { s, len };
}

fn bool verify_spec_vectors() {
    // 1. VBI boundary values per MQTT 5.0 section 1.5.5
    uint[8] vals = { 0, 127, 128, 16383, 16384, 2097151, 2097152, 268435455 };
    usz[8] sizes = { 1, 1, 2, 2, 3, 3, 4, 4 };
    char[8] tmp;
    for (usz i = 0; i < 8; i++) {
        BufWriter w = { &tmp[0], 0, 8, false };
        vbi::write_vbi(&w, vals[i]);
        if (w.err || w.pos != sizes[i]) return false;
        BufReader r = { &tmp[0], 0, w.pos, false };
        uint got = vbi::read_vbi(&r);
        if (r.err || got != vals[i] || r.pos != w.pos) return false;
    }

    // 2. Non-canonical VBI [0x80, 0x00] must be rejected
    char[2] bad_vbi = { 0x80, 0x00 };
    BufReader br = { &bad_vbi[0], 0, 2, false };
    vbi::read_vbi(&br);
    if (!br.err) return false;

    // 3. Topic filter wildcard validation
    char[12] f_good1 = { 's', 'e', 'n', 's', 'o', 'r', '/', '+', '/', 't', 'e', '#' };
    char[10] f_good2 = { 's', 'e', 'n', 's', 'o', 'r', '/', '+', '/', '#' };
    char[16] f_share = { '$', 's', 'h', 'a', 'r', 'e', '/', 'g', '1', '/', 'd', 'e', 'v', '/', '+', '/' };
    char[7]  f_bad1  = { 'a', '/', '#', '/', 'b', '/', 'c' };
    if (vbi::valid_topic_filter(str_lit(&f_good1[0], 12))) return false;
    if (!vbi::valid_topic_filter(str_lit(&f_good2[0], 10))) return false;
    if (!vbi::valid_topic_filter(str_lit(&f_share[0], 16))) return false;
    if (vbi::valid_topic_filter(str_lit(&f_bad1[0], 7))) return false;

    return true;
}

fn ulong benchmark() @export("benchmark") {
    mem::arena_reset();
    if (!verify_spec_vectors()) return 0xDEAD0001;

    ulong checksum = 0xcbf29ce484222325;
    ulong rng = 0x4d515454355f5635; // "MQTT5_V5"

    for (usz sess = 0; sess < 16; sess++) {
        mem::arena_reset();

        MqttPacket[7] pkts;
        for (usz pi = 0; pi < 7; pi++) pkts[pi] = {};

        // 0: CONNECT with will & user properties
        pkts[0].ptype = PacketType.CONNECT;
        pkts[0].clean_start = (sess & 1) == 0;
        pkts[0].keep_alive = (ushort)(30 + sess * 15);
        pkts[0].client_id = make_ascii(&rng, 8, 20, false);
        pkts[0].has_will = true;
        pkts[0].will_qos = 1;
        pkts[0].will_retain = true;
        pkts[0].will_topic = make_ascii(&rng, 10, 24, true);
        pkts[0].will_payload = make_bytes(&rng, 24);
        props::bag_add(&pkts[0].will_props, props::PROP_WILL_DELAY, 15, (Slice) { null, 0 }, (Slice) { null, 0 });
        props::bag_add(&pkts[0].will_props, props::PROP_PAYLOAD_FORMAT, 1, (Slice) { null, 0 }, (Slice) { null, 0 });
        pkts[0].has_username = true;
        pkts[0].username = make_ascii(&rng, 6, 12, false);
        pkts[0].has_password = true;
        pkts[0].password = make_bytes(&rng, 16);
        props::bag_add(&pkts[0].properties, props::PROP_SESSION_EXPIRY, 3600, (Slice) { null, 0 }, (Slice) { null, 0 });
        props::bag_add(&pkts[0].properties, props::PROP_RECEIVE_MAX, 64, (Slice) { null, 0 }, (Slice) { null, 0 });
        props::bag_add(&pkts[0].properties, props::PROP_USER_PROPERTY, 0, make_ascii(&rng, 4, 8, false), make_ascii(&rng, 4, 12, false));

        // 1: CONNACK
        pkts[1].ptype = PacketType.CONNACK;
        pkts[1].session_present = (sess & 1) != 0;
        pkts[1].reason_code = 0x00;
        props::bag_add(&pkts[1].properties, props::PROP_TOPIC_ALIAS_MAX, 16, (Slice) { null, 0 }, (Slice) { null, 0 });
        props::bag_add(&pkts[1].properties, props::PROP_MAX_PACKET_SIZE, 65536, (Slice) { null, 0 }, (Slice) { null, 0 });
        props::bag_add(&pkts[1].properties, props::PROP_ASSIGNED_CLIENT_ID, 0, make_ascii(&rng, 8, 12, false), (Slice) { null, 0 });

        // 2: SUBSCRIBE (3 filters including wildcards)
        pkts[2].ptype = PacketType.SUBSCRIBE;
        pkts[2].packet_id = (ushort)(100 + sess);
        props::bag_add(&pkts[2].properties, props::PROP_SUB_ID, (uint)(1000 + sess), (Slice) { null, 0 }, (Slice) { null, 0 });
        pkts[2].sub_count = 3;
        char[10] wf0 = { 't', 'e', 'l', 'e', 'm', '/', '+', '/', 't', 'x' };
        char[8]  wf1 = { 'f', 'l', 'e', 'e', 't', '/', '#', ' ' };
        pkts[2].subs[0] = (SubTopic) { (Slice) { mem::arena_copy(&wf0[0], 10), 10 }, 1, true, false, 1 };
        pkts[2].subs[1] = (SubTopic) { (Slice) { mem::arena_copy(&wf1[0], 7), 7 }, 2, false, true, 0 };
        pkts[2].subs[2] = (SubTopic) { make_ascii(&rng, 8, 18, true), 0, false, false, 2 };

        // 3: SUBACK
        pkts[3].ptype = PacketType.SUBACK;
        pkts[3].packet_id = pkts[2].packet_id;
        pkts[3].sub_count = 3;
        pkts[3].reason_codes[0] = 0x01;
        pkts[3].reason_codes[1] = 0x02;
        pkts[3].reason_codes[2] = 0x00;
        props::bag_add(&pkts[3].properties, props::PROP_REASON_STRING, 0, make_ascii(&rng, 6, 12, false), (Slice) { null, 0 });

        // 4: PUBLISH (QoS 1 with response topic, correlation data, multiple user properties)
        pkts[4].ptype = PacketType.PUBLISH;
        pkts[4].qos = 1;
        pkts[4].retain = (sess & 2) != 0;
        pkts[4].topic = make_ascii(&rng, 10, 28, true);
        pkts[4].packet_id = (ushort)(500 + sess);
        pkts[4].payload = make_bytes(&rng, 128 + (sess * 23));
        props::bag_add(&pkts[4].properties, props::PROP_MSG_EXPIRY, 120, (Slice) { null, 0 }, (Slice) { null, 0 });
        props::bag_add(&pkts[4].properties, props::PROP_RESPONSE_TOPIC, 0, make_ascii(&rng, 8, 16, true), (Slice) { null, 0 });
        props::bag_add(&pkts[4].properties, props::PROP_CORRELATION_DATA, 0, make_bytes(&rng, 16), (Slice) { null, 0 });
        props::bag_add(&pkts[4].properties, props::PROP_USER_PROPERTY, 0, make_ascii(&rng, 3, 6, false), make_ascii(&rng, 5, 10, false));
        props::bag_add(&pkts[4].properties, props::PROP_USER_PROPERTY, 0, make_ascii(&rng, 3, 6, false), make_ascii(&rng, 5, 10, false));

        // 5: PUBACK
        pkts[5].ptype = PacketType.PUBACK;
        pkts[5].packet_id = pkts[4].packet_id;
        pkts[5].reason_code = 0x00;

        // 6: DISCONNECT
        pkts[6].ptype = PacketType.DISCONNECT;
        pkts[6].reason_code = 0x00;
        props::bag_add(&pkts[6].properties, props::PROP_SESSION_EXPIRY, 0, (Slice) { null, 0 }, (Slice) { null, 0 });

        // Encode all 7 packets back-to-back into g_wire_a
        usz wire_pos = 0;
        for (usz i = 0; i < 7; i++) {
            usz flen = 0;
            if (!packets::encode_packet(&pkts[i], &g_wire_a[wire_pos], WIRE_CAP - wire_pos, &flen)) {
                return 0xDEAD0002;
            }
            wire_pos += flen;
        }
        checksum = mem::fnv1a_bytes(checksum, &g_wire_a[0], wire_pos);

        // Decode concatenated stream and re-encode into g_wire_b
        BufReader stream = { &g_wire_a[0], 0, wire_pos, false };
        usz re_pos = 0;
        for (usz i = 0; i < 7; i++) {
            MqttPacket dec;
            if (!packets::decode_packet(&stream, &dec)) return 0xDEAD0003;
            if (!packets::packets_equal(&pkts[i], &dec)) return 0xDEAD0004;
            usz rlen = 0;
            if (!packets::encode_packet(&dec, &g_wire_b[re_pos], WIRE_CAP - re_pos, &rlen)) {
                return 0xDEAD0005;
            }
            re_pos += rlen;
        }
        if (stream.pos != wire_pos || re_pos != wire_pos || !mem::bytes_equal(&g_wire_a[0], &g_wire_b[0], wire_pos)) {
            return 0xDEAD0006;
        }
        checksum = mem::fnv1a_u64(checksum, (ulong)wire_pos);
    }

    return checksum;
}
