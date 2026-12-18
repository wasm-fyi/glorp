module schema;
import wire;

const uint FT_INT32    = 1;
const uint FT_INT64    = 2;
const uint FT_UINT32   = 3;
const uint FT_UINT64   = 4;
const uint FT_SINT32   = 5;
const uint FT_SINT64   = 6;
const uint FT_BOOL     = 7;
const uint FT_ENUM     = 8;
const uint FT_FIXED64  = 9;
const uint FT_SFIXED64 = 10;
const uint FT_DOUBLE   = 11;
const uint FT_STRING   = 12;
const uint FT_BYTES    = 13;
const uint FT_MESSAGE  = 14;
const uint FT_FIXED32  = 15;
const uint FT_SFIXED32 = 16;
const uint FT_FLOAT    = 17;

const uint FL_OPTIONAL        = 0;
const uint FL_REPEATED        = 1;
const uint FL_REPEATED_PACKED = 2;

const uint MSG_KEY_VALUE        = 0;
const uint MSG_HISTOGRAM        = 1;
const uint MSG_RESOURCE_INFO    = 2;
const uint MSG_TRACE_SPAN_V2    = 3;
const uint MSG_SERVICE_ENV_V2   = 4;
const uint MSG_TELEMETRY_V2     = 5;
// Older v1 schemas (missing v2 fields -> captured into UnknownFieldSet!)
const uint MSG_TRACE_SPAN_V1    = 6;
const uint MSG_SERVICE_ENV_V1   = 7;
const uint MSG_TELEMETRY_V1     = 8;
const uint MSG_COUNT            = 9;

const usz MAX_FIELDS_PER_MSG = 16;

struct FieldDesc {
    uint number;
    uint ftype;
    uint label;
    uint submsg_id; // valid when ftype == FT_MESSAGE
    int oneof_id;   // -1 if not in a oneof, else >= 0
}

struct MessageDesc {
    uint id;
    usz field_count;
    FieldDesc[MAX_FIELDS_PER_MSG] fields;
}

MessageDesc[MSG_COUNT] g_descs;
bool g_descs_ready = false;

fn bool is_packable(uint ftype) {
    return ftype != FT_STRING && ftype != FT_BYTES && ftype != FT_MESSAGE;
}

fn uint expected_wire_type(uint ftype) {
    switch (ftype) {
        case FT_INT32:
        case FT_INT64:
        case FT_UINT32:
        case FT_UINT64:
        case FT_SINT32:
        case FT_SINT64:
        case FT_BOOL:
        case FT_ENUM:
            return wire::WIRE_VARINT;
        case FT_FIXED64:
        case FT_SFIXED64:
        case FT_DOUBLE:
            return wire::WIRE_I64;
        case FT_FIXED32:
        case FT_SFIXED32:
        case FT_FLOAT:
            return wire::WIRE_I32;
        default:
            return wire::WIRE_LEN;
    }
}

fn void add_field(MessageDesc* m, uint num, uint ftype, uint label, uint submsg_id, int oneof_id) {
    if (m.field_count >= MAX_FIELDS_PER_MSG) return;
    FieldDesc* f = &m.fields[m.field_count++];
    f.number = num;
    f.ftype = ftype;
    f.label = label;
    f.submsg_id = submsg_id;
    f.oneof_id = oneof_id;
}

fn void init_schemas() {
    for (usz i = 0; i < MSG_COUNT; i++) {
        g_descs[i].id = (uint)i;
        g_descs[i].field_count = 0;
    }

    // 0: KeyValue (with oneof value = 0)
    {
        MessageDesc* m = &g_descs[MSG_KEY_VALUE];
        add_field(m, 1, FT_STRING,   FL_OPTIONAL, 0, -1); // key
        add_field(m, 2, FT_STRING,   FL_OPTIONAL, 0,  0); // str_val
        add_field(m, 3, FT_INT64,    FL_OPTIONAL, 0,  0); // int_val
        add_field(m, 4, FT_SINT64,   FL_OPTIONAL, 0,  0); // sint_val
        add_field(m, 5, FT_DOUBLE,   FL_OPTIONAL, 0,  0); // double_val
        add_field(m, 6, FT_BYTES,    FL_OPTIONAL, 0,  0); // bytes_val
        add_field(m, 7, FT_BOOL,     FL_OPTIONAL, 0,  0); // bool_val
    }

    // 1: HistogramBucket
    {
        MessageDesc* m = &g_descs[MSG_HISTOGRAM];
        add_field(m, 1, FT_UINT64,   FL_REPEATED_PACKED, 0, -1); // counts
        add_field(m, 2, FT_DOUBLE,   FL_REPEATED_PACKED, 0, -1); // bounds
        add_field(m, 3, FT_SFIXED64, FL_OPTIONAL,        0, -1); // base_ns
        add_field(m, 4, FT_SINT32,   FL_OPTIONAL,        0, -1); // scale
        add_field(m, 5, FT_FIXED32,  FL_OPTIONAL,        0, -1); // flags
    }

    // 2: ResourceInfo
    {
        MessageDesc* m = &g_descs[MSG_RESOURCE_INFO];
        add_field(m, 1, FT_STRING,  FL_OPTIONAL,        0,             -1); // host
        add_field(m, 2, FT_STRING,  FL_OPTIONAL,        0,             -1); // region
        add_field(m, 3, FT_UINT32,  FL_OPTIONAL,        0,             -1); // pid
        add_field(m, 4, FT_MESSAGE, FL_REPEATED,        MSG_KEY_VALUE, -1); // tags
        add_field(m, 5, FT_INT32,   FL_REPEATED_PACKED, 0,             -1); // numa_nodes
    }

    // 3: TraceSpan v2 (full)
    {
        MessageDesc* m = &g_descs[MSG_TRACE_SPAN_V2];
        add_field(m,  1, FT_FIXED64,  FL_OPTIONAL,        0,                 -1); // span_id
        add_field(m,  2, FT_FIXED64,  FL_OPTIONAL,        0,                 -1); // parent_id
        add_field(m,  3, FT_BYTES,    FL_OPTIONAL,        0,                 -1); // trace_id
        add_field(m,  4, FT_STRING,   FL_OPTIONAL,        0,                 -1); // op_name
        add_field(m,  5, FT_INT64,    FL_OPTIONAL,        0,                 -1); // start_ns
        add_field(m,  6, FT_SINT64,   FL_OPTIONAL,        0,                 -1); // duration_ns
        add_field(m,  7, FT_ENUM,     FL_OPTIONAL,        0,                 -1); // status
        add_field(m,  8, FT_MESSAGE,  FL_REPEATED,        MSG_KEY_VALUE,     -1); // attrs
        add_field(m,  9, FT_MESSAGE,  FL_OPTIONAL,        MSG_HISTOGRAM,     -1); // hist
        add_field(m, 10, FT_SINT32,   FL_REPEATED_PACKED, 0,                 -1); // event_deltas
        add_field(m, 11, FT_FIXED32,  FL_REPEATED,        0,                 -1); // sample_ids (unpacked)
        // v2-only fields (12..15):
        add_field(m, 12, FT_UINT64,   FL_OPTIONAL,        0,                 -1); // cpu_cycles
        add_field(m, 13, FT_BYTES,    FL_OPTIONAL,        0,                 -1); // baggage_blob
        add_field(m, 14, FT_SFIXED64, FL_REPEATED_PACKED, 0,                 -1); // mem_samples
        add_field(m, 15, FT_MESSAGE,  FL_OPTIONAL,        MSG_RESOURCE_INFO, -1); // span_resource
    }

    // 4: ServiceEnvelope v2 (full)
    {
        MessageDesc* m = &g_descs[MSG_SERVICE_ENV_V2];
        add_field(m, 1, FT_STRING,  FL_OPTIONAL,        0,                 -1); // service
        add_field(m, 2, FT_SINT32,  FL_OPTIONAL,        0,                 -1); // version
        add_field(m, 3, FT_MESSAGE, FL_REPEATED,        MSG_TRACE_SPAN_V2, -1); // spans
        add_field(m, 4, FT_MESSAGE, FL_OPTIONAL,        MSG_RESOURCE_INFO, -1); // resource
        add_field(m, 5, FT_STRING,  FL_OPTIONAL,        0,                  0); // oneof auth: token
        add_field(m, 6, FT_FIXED64, FL_OPTIONAL,        0,                  0); // oneof auth: cert_fp
        // v2-only fields (7..8):
        add_field(m, 7, FT_FLOAT,   FL_REPEATED_PACKED, 0,                 -1); // load_avg
        add_field(m, 8, FT_BOOL,    FL_OPTIONAL,        0,                 -1); // priority_route
    }

    // 5: TelemetryBatch v2 (full)
    {
        MessageDesc* m = &g_descs[MSG_TELEMETRY_V2];
        add_field(m, 1, FT_FIXED64, FL_OPTIONAL,        0,                  -1); // batch_id
        add_field(m, 2, FT_UINT32,  FL_OPTIONAL,        0,                  -1); // schema_rev
        add_field(m, 3, FT_MESSAGE, FL_REPEATED,        MSG_SERVICE_ENV_V2, -1); // envelopes
        add_field(m, 4, FT_UINT32,  FL_REPEATED_PACKED, 0,                  -1); // checksums
        add_field(m, 5, FT_MESSAGE, FL_REPEATED,        MSG_KEY_VALUE,      -1); // global_meta
        // v2-only field 6:
        add_field(m, 6, FT_INT32,   FL_OPTIONAL,        0,                  -1); // signed_bias (tests negative int32)
    }

    // 6: TraceSpan v1 (partial — omits fields 12..15 so they become unknown fields!)
    {
        MessageDesc* m = &g_descs[MSG_TRACE_SPAN_V1];
        add_field(m,  1, FT_FIXED64,  FL_OPTIONAL,        0,             -1);
        add_field(m,  2, FT_FIXED64,  FL_OPTIONAL,        0,             -1);
        add_field(m,  3, FT_BYTES,    FL_OPTIONAL,        0,             -1);
        add_field(m,  4, FT_STRING,   FL_OPTIONAL,        0,             -1);
        add_field(m,  5, FT_INT64,    FL_OPTIONAL,        0,             -1);
        add_field(m,  6, FT_SINT64,   FL_OPTIONAL,        0,             -1);
        add_field(m,  7, FT_ENUM,     FL_OPTIONAL,        0,             -1);
        add_field(m,  8, FT_MESSAGE,  FL_REPEATED,        MSG_KEY_VALUE, -1);
        add_field(m,  9, FT_MESSAGE,  FL_OPTIONAL,        MSG_HISTOGRAM, -1);
        add_field(m, 10, FT_SINT32,   FL_REPEATED_PACKED, 0,             -1);
        add_field(m, 11, FT_FIXED32,  FL_REPEATED,        0,             -1);
    }

    // 7: ServiceEnvelope v1 (partial — omits 7..8 and uses TraceSpan v1)
    {
        MessageDesc* m = &g_descs[MSG_SERVICE_ENV_V1];
        add_field(m, 1, FT_STRING,  FL_OPTIONAL, 0,                 -1);
        add_field(m, 2, FT_SINT32,  FL_OPTIONAL, 0,                 -1);
        add_field(m, 3, FT_MESSAGE, FL_REPEATED, MSG_TRACE_SPAN_V1, -1);
        add_field(m, 4, FT_MESSAGE, FL_OPTIONAL, MSG_RESOURCE_INFO, -1);
        add_field(m, 5, FT_STRING,  FL_OPTIONAL, 0,                  0);
        add_field(m, 6, FT_FIXED64, FL_OPTIONAL, 0,                  0);
    }

    // 8: TelemetryBatch v1 (partial — omits field 6 and uses ServiceEnvelope v1)
    {
        MessageDesc* m = &g_descs[MSG_TELEMETRY_V1];
        add_field(m, 1, FT_FIXED64, FL_OPTIONAL,        0,                  -1);
        add_field(m, 2, FT_UINT32,  FL_OPTIONAL,        0,                  -1);
        add_field(m, 3, FT_MESSAGE, FL_REPEATED,        MSG_SERVICE_ENV_V1, -1);
        add_field(m, 4, FT_UINT32,  FL_REPEATED_PACKED, 0,                  -1);
        add_field(m, 5, FT_MESSAGE, FL_REPEATED,        MSG_KEY_VALUE,      -1);
    }

    g_descs_ready = true;
}

fn MessageDesc* get_desc(uint id) {
    if (!g_descs_ready) init_schemas();
    return &g_descs[id];
}

// Binary search over sorted field numbers
fn int find_field_index(MessageDesc* m, uint field_num) {
    usz lo = 0;
    usz hi = m.field_count;
    while (lo < hi) {
        usz mid = lo + ((hi - lo) >> 1);
        uint n = m.fields[mid].number;
        if (n == field_num) return (int)mid;
        if (n < field_num) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return -1;
}
