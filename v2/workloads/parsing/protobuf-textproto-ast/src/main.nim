{.push checks: off.}

import strpool, proto_ast, proto_parser, textproto_parser

const ProtoSchema1 = cstring"""
syntax = "proto3";
package glorp.telemetry.v3;
import public "google/protobuf/any.proto";
option go_package = "glorp/telemetry/v3;telemetryv3";

enum Severity {
  option allow_alias = true;
  SEVERITY_UNSPECIFIED = 0;
  SEVERITY_INFO = 1;
  SEVERITY_NOTICE = 1;
  SEVERITY_ERROR = -2;
}

message MetricEnvelope {
  reserved 99, 100 to 120, "legacy_tag";
  message LabelEntry {
    string key = 1;
    string val = 2;
  }
  string service_name = 1 [json_name = "serviceName"];
  int64 timestamp_ns = 2;
  Severity severity = 3;
  repeated LabelEntry labels = 4;
  map<string, double> gauges = 5;
  oneof payload {
    string log_line = 6;
    bytes raw_trace = 7;
    int32 exit_code = 8;
  }
  optional string trace_id = 9;
  google.protobuf.Any ext = 10;
}

service TelemetryIngestor {
  rpc Publish (MetricEnvelope) returns (MetricEnvelope) {
    option (google.api.http) = { post: "/v3/telemetry" body: "*" };
  }
  rpc StreamEvents (stream MetricEnvelope) returns (stream MetricEnvelope);
}
"""

const TextPayload1 = cstring"""
# Telemetry envelope sample with C-style escaped concatenated strings
service_name: "edge-" "ingress-\x76" "3"
timestamp_ns: 1700000420000
severity: SEVERITY_ERROR
labels <
  key: "region"
  val: "us-west-2\nzone=\"a\""
>
labels {
  key: "pod"
  val: "gateway-\141\u0039"
}
gauges: [
  { key: "cpu_pct" value: 42.75 },
  { key: "mem_mb" value: 128.5 }
]
log_line: "accepted request " "status=200\t" "ok=true"
trace_id: "0af7651916cd43dd8448eb211c80319c"
ext {
  [type.googleapis.com/glorp.telemetry.v3.LabelEntry] {
    key: "codec"
    val: "proto3"
  }
}
"""

const TextPayload2 = cstring"""
service_name: "billing-worker"
timestamp_ns: -4096
severity: SEVERITY_INFO
log_line: "first branch"
exit_code: -17
unknown_extra_field: 0xdeadbeef
"""

var
  gPool: StrPool
  gSchema: ProtoSchema
  gDoc: TextProtoDoc

proc hashSchema(pool: StrPool, s: ProtoSchema): uint64 =
  var h: uint64 = 0x50524f544f334944'u64
  h = pool.spanHash(s.syntax, h)
  h = pool.spanHash(s.pkg, h)
  h = (h xor uint64(s.msgCount)) * 1099511628211'u64
  h = (h xor uint64(s.fieldCount)) * 1099511628211'u64
  h = (h xor uint64(s.oneofCount)) * 1099511628211'u64
  h = (h xor uint64(s.enumCount)) * 1099511628211'u64
  h = (h xor uint64(s.svcCount)) * 1099511628211'u64
  h = (h xor uint64(s.errorCount)) * 1099511628211'u64
  h = (h xor uint64(s.duplicateTagCount)) * 1099511628211'u64

  for i in 0 ..< s.msgCount:
    let m = s.msgs[i]
    h = pool.spanHash(m.name, h)
    # Sign-extend int16 parentMsg/counts -> exercises sign-ext
    let pm = int32(m.parentMsg)
    h = (h xor cast[uint64](int64(pm))) * 1099511628211'u64
    h = (h xor uint64(m.fieldCount)) * 1099511628211'u64

  for i in 0 ..< s.fieldCount:
    let f = s.fields[i]
    h = pool.spanHash(f.name, h)
    h = pool.spanHash(f.typeName, h)
    h = (h xor uint64(ord(f.label))) * 1099511628211'u64
    h = (h xor cast[uint64](int64(f.number))) * 1099511628211'u64
    h = (h xor cast[uint64](int64(int32(f.oneofIdx)))) * 1099511628211'u64

  for i in 0 ..< s.enumValCount:
    let ev = s.enumVals[i]
    h = pool.spanHash(ev.name, h)
    h = (h xor cast[uint64](int64(ev.number))) * 1099511628211'u64

  for i in 0 ..< s.rpcCount:
    let r = s.rpcs[i]
    h = pool.spanHash(r.name, h)
    h = pool.spanHash(r.reqType, h)
    h = pool.spanHash(r.respType, h)
  h

proc hashTextDoc(pool: StrPool, d: TextProtoDoc): uint64 =
  var h: uint64 = 0x5445585450524f54'u64
  h = (h xor uint64(d.nodeCount)) * 1099511628211'u64
  h = (h xor uint64(d.unknownFields)) * 1099511628211'u64
  h = (h xor uint64(d.oneofConflicts)) * 1099511628211'u64
  h = (h xor uint64(d.errorCount)) * 1099511628211'u64
  for i in 0 ..< d.nodeCount:
    let n = d.nodes[i]
    h = pool.spanHash(n.name, h)
    h = (h xor uint64(ord(n.kind))) * 1099511628211'u64
    h = (h xor cast[uint64](n.intVal)) * 1099511628211'u64
    h = (h xor n.floatBits) * 1099511628211'u64
    h = pool.spanHash(n.strVal, h)
    h = (h xor cast[uint64](int64(int32(n.schemaFieldIdx)))) * 1099511628211'u64
  h

proc benchmark*(): uint64 {.exportc.} =
  var acc: uint64 = 0x9e3779b97f4a7c15'u64
  for iter in 0 ..< 32:
    initPool(gPool)
    parseProtoFile(ProtoSchema1, gPool, gSchema)
    acc = acc xor hashSchema(gPool, gSchema)

    parseTextProto(TextPayload1, gPool, gSchema, cstring("MetricEnvelope"), gDoc)
    acc = (acc * 1099511628211'u64) xor hashTextDoc(gPool, gDoc)

    parseTextProto(TextPayload2, gPool, gSchema, cstring("MetricEnvelope"), gDoc)
    acc = (acc * 1099511628211'u64) xor hashTextDoc(gPool, gDoc)
    acc = acc xor uint64(iter)
  acc
