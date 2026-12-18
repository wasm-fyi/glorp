module main;
import mem;
import wire;
import schema;
import unknown;
import codec;
import corpus;

const usz WIRE_BUF_CAP = 262144;

char[WIRE_BUF_CAP] g_wire_a;
char[WIRE_BUF_CAP] g_wire_b;
char[WIRE_BUF_CAP] g_wire_c;

fn ulong benchmark() @export("benchmark") {
    mem::arena_reset();
    schema::init_schemas();

    // Phase 1: Official Protobuf wire format conformance self-checks
    if (!corpus::verify_spec_vectors()) {
        return 0xDEAD0001;
    }

    ulong checksum = 0xcbf29ce484222325;

    // Phase 2: Multi-batch nested encode -> decode -> v1 downgrade w/ unknown preservation -> v2 recovery
    for (ulong round = 0; round < 10; round++) {
        mem::arena_reset();
        DynamicMessage* orig_v2 = corpus::build_batch_v2(0x123456789abcdef0 + round * 0x9e3779b97f4a7c15);
        if (orig_v2 == null) return 0xDEAD0002;

        // 2a. Exact size calculation + full v2 binary wire encoding
        usz predicted_sz = codec::compute_message_size(orig_v2);
        usz len_a = 0;
        if (!codec::encode_message(orig_v2, &g_wire_a[0], WIRE_BUF_CAP, &len_a)) return 0xDEAD0003;
        if (len_a != predicted_sz) return 0xDEAD0004;

        checksum = mem::fnv1a_mix_bytes(checksum, &g_wire_a[0], len_a);

        // 2b. Full v2 decode + structural deep equality + canonical re-encode byte equality
        DynamicMessage* dec_v2 = codec::msg_new(schema::MSG_TELEMETRY_V2);
        if (dec_v2 == null || !codec::decode_message(dec_v2, &g_wire_a[0], len_a)) return 0xDEAD0005;
        if (!codec::messages_equal(orig_v2, dec_v2)) return 0xDEAD0006;

        usz len_b = 0;
        if (!codec::encode_message(dec_v2, &g_wire_b[0], WIRE_BUF_CAP, &len_b)) return 0xDEAD0007;
        if (len_a != len_b || !mem::bytes_equal(&g_wire_a[0], &g_wire_b[0], len_a)) return 0xDEAD0008;

        // 2c. Schema evolution: decode v2 bytes with older v1 schema!
        // All v2-only fields across 3 nesting levels + SGROUP #77 must be preserved in UnknownSet.
        DynamicMessage* dec_v1 = codec::msg_new(schema::MSG_TELEMETRY_V1);
        if (dec_v1 == null || !codec::decode_message(dec_v1, &g_wire_a[0], len_a)) return 0xDEAD0009;
        if (dec_v1.unknowns.count == 0) return 0xDEAD000a;

        // Re-encode from v1 (preserving unknown fields verbatim)
        usz len_c = 0;
        if (!codec::encode_message(dec_v1, &g_wire_c[0], WIRE_BUF_CAP, &len_c)) return 0xDEAD000b;
        checksum = mem::fnv1a_mix_bytes(checksum, &g_wire_c[0], len_c);

        // Decode v1's re-encoded bytes back with v2 schema: EVERY v2 field must survive intact!
        DynamicMessage* recovered_v2 = codec::msg_new(schema::MSG_TELEMETRY_V2);
        if (recovered_v2 == null || !codec::decode_message(recovered_v2, &g_wire_c[0], len_c)) return 0xDEAD000c;
        if (!codec::messages_equal(orig_v2, recovered_v2)) return 0xDEAD000d;

        checksum = codec::hash_message(checksum, recovered_v2);
        checksum = codec::hash_message(checksum, dec_v1);
    }

    // Phase 3: Wire-level concatenation merge semantics (Protobuf spec: concat(A, B) == merge(A, B))
    {
        mem::arena_reset();
        DynamicMessage* part1 = corpus::build_batch_v2(0xaaaa111122223333);
        DynamicMessage* part2 = corpus::build_batch_v2(0xbbbb444455556666);
        usz l1 = 0;
        usz l2 = 0;
        if (!codec::encode_message(part1, &g_wire_a[0], WIRE_BUF_CAP, &l1)) return 0xDEAD000e;
        if (!codec::encode_message(part2, &g_wire_b[0], WIRE_BUF_CAP, &l2)) return 0xDEAD000f;
        if (l1 + l2 > WIRE_BUF_CAP) return 0xDEAD0010;

        // Concatenate wire streams A || B into C
        mem::memcpy(&g_wire_c[0], &g_wire_a[0], l1);
        mem::memcpy(&g_wire_c[l1], &g_wire_b[0], l2);

        // Decode concatenated stream at once
        DynamicMessage* merged_concat = codec::msg_new(schema::MSG_TELEMETRY_V2);
        if (!codec::decode_message(merged_concat, &g_wire_c[0], l1 + l2)) return 0xDEAD0011;

        // Decode incrementally (part1 then merge part2)
        DynamicMessage* merged_inc = codec::msg_new(schema::MSG_TELEMETRY_V2);
        if (!codec::decode_message(merged_inc, &g_wire_a[0], l1)) return 0xDEAD0012;
        if (!codec::decode_message(merged_inc, &g_wire_b[0], l2)) return 0xDEAD0013;

        if (!codec::messages_equal(merged_concat, merged_inc)) return 0xDEAD0014;
        // Repeated envelopes must have concatenated (4 + 4 = 8)
        if (merged_concat.slots[2].rep_count != 8) return 0xDEAD0015;
        checksum = codec::hash_message(checksum, merged_concat);
    }

    return checksum;
}
