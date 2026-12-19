#include "corpus.hpp"

namespace js2020 {

namespace {

// Schema 0: Cloud Edge Deployment & Service Mesh Manifest
// Exercises: $defs, recursive $ref, $anchor, allOf, oneOf, patternProperties,
// unevaluatedProperties, uniqueItems on objects, formats (uuid, hostname, ipv4, ipv6, date-time, duration, uri).
static const char kSchemaMesh[] = R"JSON({
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "type": "object",
  "$defs": {
    "semver": {
      "$anchor": "semver",
      "type": "string",
      "pattern": "^[0-9]+\\.[0-9]+\\.[0-9]+$"
    },
    "portMapping": {
      "type": "object",
      "required": ["containerPort", "protocol"],
      "properties": {
        "containerPort": { "type": "integer", "minimum": 1, "maximum": 65535 },
        "hostPort": { "type": "integer", "minimum": 1, "maximum": 65535 },
        "protocol": { "enum": ["TCP", "UDP", "QUIC"] }
      },
      "additionalProperties": false
    },
    "endpoint": {
      "type": "object",
      "required": ["host", "address"],
      "properties": {
        "host": { "type": "string", "format": "hostname" },
        "address": {
          "oneOf": [
            { "type": "string", "format": "ipv4" },
            { "type": "string", "format": "ipv6" }
          ]
        },
        "healthUri": { "type": "string", "format": "uri" }
      },
      "additionalProperties": false
    },
    "containerSpec": {
      "type": "object",
      "required": ["name", "image", "ports", "cpuMillis"],
      "properties": {
        "name": { "type": "string", "minLength": 2, "maxLength": 48, "pattern": "^[a-z][-a-z0-9]*$" },
        "image": { "type": "string", "minLength": 5 },
        "version": { "$ref": "#semver" },
        "cpuMillis": { "type": "integer", "minimum": 50, "maximum": 64000, "multipleOf": 50 },
        "memoryMb": { "type": "integer", "minimum": 32, "maximum": 131072 },
        "ports": {
          "type": "array",
          "minItems": 1,
          "maxItems": 16,
          "uniqueItems": true,
          "items": { "$ref": "#/$defs/portMapping" }
        },
        "sidecars": {
          "type": "array",
          "maxItems": 4,
          "items": { "$ref": "#/$defs/containerSpec" }
        }
      },
      "additionalProperties": false
    }
  },
  "allOf": [
    {
      "required": ["deploymentId", "createdAt", "timeout", "endpoints", "workload"],
      "properties": {
        "deploymentId": { "type": "string", "format": "uuid" },
        "createdAt": { "type": "string", "format": "date-time" },
        "timeout": { "type": "string", "format": "duration" },
        "tier": { "enum": ["edge", "regional", "core"] },
        "endpoints": {
          "type": "array",
          "minItems": 1,
          "uniqueItems": true,
          "items": { "$ref": "#/$defs/endpoint" }
        },
        "workload": { "$ref": "#/$defs/containerSpec" }
      }
    },
    {
      "patternProperties": {
        "^x-meta-": { "type": "string", "minLength": 1, "maxLength": 64 }
      }
    }
  ],
  "unevaluatedProperties": false
})JSON";

// Schema 1: Global E-Commerce Checkout & Payment Order
// Exercises: if/then/else, oneOf polymorphic payment, dependentRequired, dependentSchemas,
// prefixItems + items + contains + minContains + maxContains, exclusiveMinimum, multipleOf.
static const char kSchemaCheckout[] = R"JSON({
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "type": "object",
  "$defs": {
    "cardPayment": {
      "type": "object",
      "required": ["method", "last4", "expMonth", "expYear"],
      "properties": {
        "method": { "const": "card" },
        "last4": { "type": "string", "pattern": "^[0-9][0-9][0-9][0-9]$" },
        "expMonth": { "type": "integer", "minimum": 1, "maximum": 12 },
        "expYear": { "type": "integer", "minimum": 2025, "maximum": 2040 }
      },
      "additionalProperties": false
    },
    "sepaPayment": {
      "type": "object",
      "required": ["method", "iban", "mandateRef"],
      "properties": {
        "method": { "const": "sepa" },
        "iban": { "type": "string", "minLength": 15, "maxLength": 34 },
        "mandateRef": { "type": "string", "format": "uuid" }
      },
      "additionalProperties": false
    },
    "walletPayment": {
      "type": "object",
      "required": ["method", "provider", "token"],
      "properties": {
        "method": { "const": "wallet" },
        "provider": { "enum": ["apple", "google", "shop"] },
        "token": { "type": "string", "minLength": 12 }
      },
      "additionalProperties": false
    },
    "lineItem": {
      "type": "object",
      "required": ["sku", "qty", "unitCents", "category"],
      "properties": {
        "sku": { "type": "string", "pattern": "^SKU-[0-9]+$" },
        "qty": { "type": "integer", "exclusiveMinimum": 0, "maximum": 1000 },
        "unitCents": { "type": "integer", "minimum": 10, "multipleOf": 5 },
        "category": { "enum": ["hardware", "software", "service", "shipping"] }
      }
    }
  },
  "required": ["orderId", "customerEmail", "country", "currency", "totalCents", "payment", "items", "routeHops"],
  "properties": {
    "orderId": { "type": "string", "format": "uuid" },
    "customerEmail": { "type": "string", "format": "email" },
    "country": { "enum": ["US", "DE", "FR", "JP", "GB"] },
    "currency": { "enum": ["USD", "EUR", "JPY", "GBP"] },
    "totalCents": { "type": "number", "exclusiveMinimum": 0, "maximum": 100000000 },
    "vatId": { "type": "string", "minLength": 8, "maxLength": 16 },
    "stateTaxCode": { "type": "string", "pattern": "^[A-Z][A-Z]-[0-9]+$" },
    "couponCode": { "type": "string", "minLength": 4 },
    "discountCents": { "type": "integer", "minimum": 1 },
    "giftWrap": { "type": "boolean" },
    "giftMessage": { "type": "string", "minLength": 1, "maxLength": 120 },
    "payment": {
      "oneOf": [
        { "$ref": "#/$defs/cardPayment" },
        { "$ref": "#/$defs/sepaPayment" },
        { "$ref": "#/$defs/walletPayment" }
      ]
    },
    "items": {
      "type": "array",
      "minItems": 1,
      "maxItems": 20,
      "items": { "$ref": "#/$defs/lineItem" },
      "contains": {
        "type": "object",
        "properties": {
          "category": { "enum": ["hardware", "software", "service"] }
        },
        "required": ["category"]
      },
      "minContains": 1,
      "maxContains": 10
    },
    "routeHops": {
      "type": "array",
      "prefixItems": [
        { "type": "string", "enum": ["edge-ingress"] },
        { "type": "integer", "minimum": 1, "maximum": 999 }
      ],
      "items": { "type": "string", "format": "hostname" },
      "minItems": 2,
      "maxItems": 6
    }
  },
  "dependentRequired": {
    "couponCode": ["discountCents"]
  },
  "dependentSchemas": {
    "giftWrap": {
      "if": { "properties": { "giftWrap": { "const": true } }, "required": ["giftWrap"] },
      "then": { "required": ["giftMessage"] }
    }
  },
  "if": {
    "properties": { "country": { "enum": ["DE", "FR"] } },
    "required": ["country"]
  },
  "then": {
    "required": ["vatId"],
    "properties": { "currency": { "const": "EUR" } }
  },
  "else": {
    "if": {
      "properties": { "country": { "const": "US" } },
      "required": ["country"]
    },
    "then": {
      "required": ["stateTaxCode"],
      "properties": { "currency": { "const": "USD" } }
    }
  }
})JSON";

// Schema 2: API Telemetry Event & Audit Envelope
// Exercises: $dynamicAnchor/$dynamicRef, propertyNames, minProperties/maxProperties,
// not, json-pointer, date, time, regex format, unevaluatedItems, union type arrays.
static const char kSchemaTelemetry[] = R"JSON({
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$dynamicAnchor": "meta",
  "type": "object",
  "$defs": {
    "envelope": {
      "$dynamicAnchor": "payload",
      "type": "object",
      "required": ["eventDate", "eventTime", "patchPath", "filterRegex", "severity", "tags", "metrics"],
      "properties": {
        "eventDate": { "type": "string", "format": "date" },
        "eventTime": { "type": "string", "format": "time" },
        "patchPath": { "type": "string", "format": "json-pointer" },
        "filterRegex": { "type": "string", "format": "regex" },
        "severity": { "type": ["string", "integer"] },
        "note": { "type": ["string", "null"] },
        "tags": {
          "type": "object",
          "minProperties": 1,
          "maxProperties": 8,
          "propertyNames": { "pattern": "^[a-z][a-z0-9_]*$", "maxLength": 24 },
          "additionalProperties": { "type": "string", "minLength": 1 }
        },
        "metrics": {
          "type": "array",
          "prefixItems": [
            { "type": "string", "minLength": 2 },
            { "type": "number", "minimum": 0 }
          ],
          "unevaluatedItems": { "type": "boolean" },
          "minItems": 2,
          "maxItems": 4
        }
      },
      "not": {
        "properties": {
          "severity": { "const": "FORBIDDEN" }
        },
        "required": ["severity"]
      }
    }
  },
  "$dynamicRef": "#payload"
})JSON";

// Schema 3: Recursive AST Filter Tree
// Exercises: deep recursive $ref to root/defs, oneOf, anyOf, uniqueItems, nested evaluation.
static const char kSchemaAst[] = R"JSON({
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$defs": {
    "expr": {
      "oneOf": [
        {
          "type": "object",
          "required": ["op", "args"],
          "properties": {
            "op": { "enum": ["and", "or"] },
            "args": {
              "type": "array",
              "minItems": 2,
              "maxItems": 6,
              "uniqueItems": true,
              "items": { "$ref": "#/$defs/expr" }
            }
          },
          "additionalProperties": false
        },
        {
          "type": "object",
          "required": ["op", "arg"],
          "properties": {
            "op": { "const": "not" },
            "arg": { "$ref": "#/$defs/expr" }
          },
          "additionalProperties": false
        },
        {
          "type": "object",
          "required": ["op", "field", "value"],
          "properties": {
            "op": { "enum": ["eq", "ne", "gt", "lt", "in"] },
            "field": { "type": "string", "pattern": "^[a-z][a-z0-9_.]*$" },
            "value": {
              "anyOf": [
                { "type": "string", "minLength": 1 },
                { "type": "number" },
                { "type": "boolean" },
                { "type": "array", "minItems": 1, "uniqueItems": true, "items": { "type": "string" } }
              ]
            }
          },
          "additionalProperties": false
        }
      ]
    }
  },
  "$ref": "#/$defs/expr"
})JSON";

void append_hex_uuid(StrBuf &b, uint64_t a, uint64_t c) {
    static const char kHex[] = "0123456789abcdef";
    uint8_t bytes[16];
    for (int i = 0; i < 8; ++i) bytes[i] = static_cast<uint8_t>((a >> (i * 8)) & 0xFF);
    for (int i = 0; i < 8; ++i) bytes[8 + i] = static_cast<uint8_t>((c >> (i * 8)) & 0xFF);
    bytes[6] = static_cast<uint8_t>((bytes[6] & 0x0F) | 0x40);
    bytes[8] = static_cast<uint8_t>((bytes[8] & 0x3F) | 0x80);
    for (int i = 0; i < 16; ++i) {
        if (i == 4 || i == 6 || i == 8 || i == 10) b.push('-');
        b.push(kHex[(bytes[i] >> 4) & 0xF]);
        b.push(kHex[bytes[i] & 0xF]);
    }
}

StrView build_mesh_doc(Arena &arena, uint64_t &rng, uint32_t idx, bool mutate_invalid, uint32_t mutation) {
    StrBuf b;
    uint64_t u1 = glorp_splitmix64(&rng);
    uint64_t u2 = glorp_splitmix64(&rng);
    b.append("{\"deploymentId\":\"");
    if (mutate_invalid && mutation == 0) {
        b.append("not-a-valid-uuid-1234");
    } else {
        append_hex_uuid(b, u1, u2);
    }
    b.append("\",\"createdAt\":\"");
    if (mutate_invalid && mutation == 1) {
        b.append("2025-02-29T12:30:00Z"); // 2025 is not a leap year!
    } else {
        uint32_t day = 1 + static_cast<uint32_t>(idx % 28);
        b.append("2024-02-");
        b.push(static_cast<char>('0' + day / 10));
        b.push(static_cast<char>('0' + day % 10));
        b.append("T14:22:09.125Z");
    }
    b.append("\",\"timeout\":\"");
    if (mutate_invalid && mutation == 2) {
        b.append("P30X");
    } else {
        b.append("PT");
        b.append_u64(15 + (idx % 45));
        b.append("S");
    }
    b.append("\",\"tier\":\"");
    const char *tiers[3] = {"edge", "regional", "core"};
    b.append(tiers[idx % 3]);
    b.append("\",\"endpoints\":[");
    uint32_t nep = 2 + (idx % 3);
    for (uint32_t e = 0; e < nep; ++e) {
        if (e > 0) b.push(',');
        uint32_t ep_id = (mutate_invalid && mutation == 3 && e == 1) ? 0 : e;
        b.append("{\"host\":\"pop-");
        b.append_u64(ep_id);
        b.append(".edge.glorp.dev\",\"address\":\"");
        if (mutate_invalid && mutation == 4 && e == 0) {
            b.append("999.12.0.1");
        } else if ((ep_id + idx) % 2 == 0) {
            b.append("10.24.");
            b.append_u64((idx + ep_id) % 250);
            b.push('.');
            b.append_u64(10 + ep_id);
        } else {
            b.append("2001:db8:85a3::");
            b.append_u64(100 + ep_id);
        }
        b.append("\",\"healthUri\":\"https://pop-");
        b.append_u64(ep_id);
        b.append(".edge.glorp.dev/healthz\"}");
    }
    b.append("],\"workload\":{\"name\":\"edge-proxy-");
    b.append_u64(idx % 97);
    b.append("\",\"image\":\"ghcr.io/glorp/proxy:2026\",\"version\":\"");
    if (mutate_invalid && mutation == 5) {
        b.append("v1.2");
    } else {
        b.append("2.");
        b.append_u64(idx % 10);
        b.push('.');
        b.append_u64(idx % 7);
    }
    b.append("\",\"cpuMillis\":");
    b.append_u64((mutate_invalid && mutation == 6) ? 125 : (200 + (idx % 8) * 50));
    b.append(",\"memoryMb\":512,\"ports\":[{\"containerPort\":8080,\"protocol\":\"TCP\"},");
    if (mutate_invalid && mutation == 7) {
        // Reordered keys, structurally equal -> must fail uniqueItems!
        b.append("{\"protocol\":\"TCP\",\"containerPort\":8080}");
    } else {
        b.append("{\"containerPort\":8443,\"hostPort\":443,\"protocol\":\"QUIC\"}");
    }
    b.append("],\"sidecars\":[{\"name\":\"metrics-agent\",\"image\":\"ghcr.io/glorp/otel:1\",\"cpuMillis\":100,\"ports\":[{\"containerPort\":9090,\"protocol\":\"TCP\"}]}]}");
    b.append(",\"x-meta-region\":\"us-west-2\"");
    if (mutate_invalid && mutation == 8) {
        b.append(",\"rogueExtraField\":123"); // fails unevaluatedProperties: false!
    }
    b.push('}');
    return arena.copy_str(b.data, b.len);
}

StrView build_checkout_doc(Arena &arena, uint64_t &rng, uint32_t idx, bool mutate_invalid, uint32_t mutation) {
    StrBuf b;
    uint64_t u1 = glorp_splitmix64(&rng);
    uint64_t u2 = glorp_splitmix64(&rng);
    const char *countries[4] = {"DE", "FR", "US", "JP"};
    const char *currencies[4] = {"EUR", "EUR", "USD", "JPY"};
    uint32_t ci = idx % 4;

    b.append("{\"orderId\":\"");
    append_hex_uuid(b, u1, u2);
    b.append("\",\"customerEmail\":\"");
    if (mutate_invalid && mutation == 0) {
        b.append("broken..mail@bad..host");
    } else {
        b.append("buyer");
        b.append_u64(idx);
        b.append("@shop.example.org");
    }
    b.append("\",\"country\":\"");
    b.append(countries[ci]);
    b.append("\",\"currency\":\"");
    if (mutate_invalid && mutation == 1) {
        // Trigger if/then mismatch on EU/US currency
        b.append(ci == 2 ? "EUR" : "USD");
        if (ci == 3) {
            // force DE with USD
            b.clear();
            return build_checkout_doc(arena, rng, 0, true, 1);
        }
    } else {
        b.append(currencies[ci]);
    }
    b.append("\",\"totalCents\":");
    b.append_u64((mutate_invalid && mutation == 2) ? 0 : (1500 + (idx % 50) * 100));

    if (ci == 0 || ci == 1) {
        if (!(mutate_invalid && mutation == 3)) {
            b.append(",\"vatId\":\"EU998877665\"");
        }
    } else if (ci == 2) {
        if (!(mutate_invalid && mutation == 3)) {
            b.append(",\"stateTaxCode\":\"CA-94107\"");
        }
    } else if (mutate_invalid && mutation == 3) {
        // Force dependentRequired failure on JP
        b.append(",\"couponCode\":\"SAVE20\"");
    }

    if ((idx % 3 == 0 && !(mutate_invalid && mutation == 3 && ci == 3)) || (mutate_invalid && mutation == 4)) {
        b.append(",\"couponCode\":\"EDGE10\"");
        if (!(mutate_invalid && mutation == 4)) {
            b.append(",\"discountCents\":250");
        }
    }
    if (idx % 2 == 0 || (mutate_invalid && mutation == 5)) {
        b.append(",\"giftWrap\":true");
        if (!(mutate_invalid && mutation == 5)) {
            b.append(",\"giftMessage\":\"Enjoy your edge cluster!\"");
        }
    }

    b.append(",\"payment\":");
    uint32_t pm = idx % 3;
    if (mutate_invalid && mutation == 6) {
        // Matches zero oneOf branches
        b.append("{\"method\":\"wire\",\"acct\":\"123\"}");
    } else if (pm == 0) {
        b.append("{\"method\":\"card\",\"last4\":\"4242\",\"expMonth\":11,\"expYear\":2029}");
    } else if (pm == 1) {
        b.append("{\"method\":\"sepa\",\"iban\":\"DE89370400440532013000\",\"mandateRef\":\"");
        append_hex_uuid(b, u2, u1 ^ 0x55AAULL);
        b.append("\"}");
    } else {
        b.append("{\"method\":\"wallet\",\"provider\":\"apple\",\"token\":\"tok_live_9876543210ab\"}");
    }

    b.append(",\"items\":[");
    if (mutate_invalid && mutation == 7) {
        // Only shipping -> fails contains (must contain hardware/software/service)
        b.append("{\"sku\":\"SKU-900\",\"qty\":1,\"unitCents\":500,\"category\":\"shipping\"}");
    } else {
        b.append("{\"sku\":\"SKU-101\",\"qty\":2,\"unitCents\":1250,\"category\":\"hardware\"},");
        b.append("{\"sku\":\"SKU-202\",\"qty\":1,\"unitCents\":500,\"category\":\"shipping\"}");
    }
    b.append("],\"routeHops\":[\"");
    b.append((mutate_invalid && mutation == 8) ? "wrong-ingress" : "edge-ingress");
    b.append("\",");
    b.append_u64(1 + (idx % 90));
    b.append(",\"pop-a.glorp.net\",\"pop-b.glorp.net\"]}");
    return arena.copy_str(b.data, b.len);
}

StrView build_telemetry_doc(Arena &arena, uint32_t idx, bool mutate_invalid, uint32_t mutation) {
    StrBuf b;
    b.append("{\"eventDate\":\"");
    b.append((mutate_invalid && mutation == 0) ? "2026-13-40" : "2026-12-18");
    b.append("\",\"eventTime\":\"");
    b.append((mutate_invalid && mutation == 1) ? "25:99:00Z" : "18:45:12.500+02:00");
    b.append("\",\"patchPath\":\"");
    b.append((mutate_invalid && mutation == 2) ? "/bad~2escape" : "/spec/containers/0/env~1name");
    b.append("\",\"filterRegex\":\"");
    b.append((mutate_invalid && mutation == 3) ? "[unclosed" : "^edge-[a-z]+-[0-9]+$");
    b.append("\",\"severity\":");
    if (mutate_invalid && mutation == 4) {
        b.append("\"FORBIDDEN\""); // triggers not
    } else if (idx % 2 == 0) {
        b.append("\"WARN\"");
    } else {
        b.append_u64(1 + (idx % 5));
    }
    b.append(",\"note\":");
    b.append((idx % 2 == 0) ? "null" : "\"edge latency spike\"");
    b.append(",\"tags\":{\"env\":\"prod\",\"");
    b.append((mutate_invalid && mutation == 5) ? "BAD-KEY!" : "service_name");
    b.append("\":\"gateway\"},\"metrics\":[\"p99_ms\",");
    b.append_u64(12 + (idx % 200));
    b.append(",");
    b.append((mutate_invalid && mutation == 6) ? "999" : "true"); // unevaluatedItems must be boolean
    b.append("]}");
    return arena.copy_str(b.data, b.len);
}

void append_ast_node(StrBuf &b, uint32_t depth, uint32_t seed, bool dup_branch, bool bad_field) {
    if (depth == 0) {
        b.append("{\"op\":\"");
        const char *ops[4] = {"eq", "ne", "gt", "in"};
        uint32_t op_idx = seed % 4;
        b.append(ops[op_idx]);
        b.append("\",\"field\":\"");
        b.append(bad_field ? "99INVALID" : "req.tenant_");
        if (!bad_field) b.append_u64(seed % 19);
        b.append("\",\"value\":");
        if (op_idx == 3) {
            b.append("[\"alpha\",\"beta\",\"gamma_");
            b.append_u64(seed % 11);
            b.append("\"]");
        } else if (op_idx == 2) {
            b.append_u64(10 + (seed % 500));
        } else {
            b.append("\"val_");
            b.append_u64(seed % 37);
            b.append("\"");
        }
        b.push('}');
        return;
    }
    if (seed % 5 == 0) {
        b.append("{\"op\":\"not\",\"arg\":");
        append_ast_node(b, depth - 1, seed * 7 + 3, dup_branch, bad_field);
        b.push('}');
        return;
    }
    b.append("{\"op\":\"");
    b.append((seed % 2 == 0) ? "and" : "or");
    b.append("\",\"args\":[");
    append_ast_node(b, depth - 1, seed * 3 + 1, false, bad_field);
    b.push(',');
    if (dup_branch) {
        // Exact duplicate AST subtree -> fails uniqueItems on recursive objects!
        append_ast_node(b, depth - 1, seed * 3 + 1, false, bad_field);
    } else {
        append_ast_node(b, depth - 1, seed * 3 + 2, false, false);
        if (depth >= 2) {
            b.push(',');
            append_ast_node(b, depth - 2, seed * 5 + 11, false, false);
        }
    }
    b.append("]}");
}

StrView build_ast_doc(Arena &arena, uint32_t idx, bool mutate_invalid, uint32_t mutation) {
    StrBuf b;
    uint32_t depth = 2 + (idx % 2);
    if (mutate_invalid && mutation == 0) {
        append_ast_node(b, depth, idx + 1, true, false);
    } else if (mutate_invalid && mutation == 1) {
        append_ast_node(b, depth, idx + 1, false, true);
    } else if (mutate_invalid && mutation == 2) {
        // Unary args array fails minItems: 2
        b.append("{\"op\":\"and\",\"args\":[{\"op\":\"eq\",\"field\":\"req.path\",\"value\":\"/v2\"}]}");
    } else {
        append_ast_node(b, depth, idx + 1, false, false);
    }
    return arena.copy_str(b.data, b.len);
}

} // namespace

StrView get_schema_json(uint32_t index) {
    switch (index) {
        case 0: return StrView::from_cstr(kSchemaMesh);
        case 1: return StrView::from_cstr(kSchemaCheckout);
        case 2: return StrView::from_cstr(kSchemaTelemetry);
        case 3: return StrView::from_cstr(kSchemaAst);
        default: return {};
    }
}

Vec<TestCase> generate_corpus(Arena &arena) {
    Vec<TestCase> out;
    out.reserve(320);
    uint64_t rng = 0x202012CAFEBABE01ULL;

    // 90 Mesh Deployment docs (54 valid, 36 mutated invalid across 9 mutations)
    for (uint32_t i = 0; i < 90; ++i) {
        bool inv = (i % 5 >= 3);
        uint32_t mut = (i / 5) % 9;
        out.push(TestCase{0, !inv, build_mesh_doc(arena, rng, i, inv, mut)});
    }
    // 90 Checkout docs (54 valid, 36 mutated invalid across 9 mutations)
    for (uint32_t i = 0; i < 90; ++i) {
        bool inv = (i % 5 >= 3);
        uint32_t mut = (i / 5) % 9;
        out.push(TestCase{1, !inv, build_checkout_doc(arena, rng, i, inv, mut)});
    }
    // 70 Telemetry docs (42 valid, 28 mutated invalid across 7 mutations)
    for (uint32_t i = 0; i < 70; ++i) {
        bool inv = (i % 5 >= 3);
        uint32_t mut = (i / 5) % 7;
        out.push(TestCase{2, !inv, build_telemetry_doc(arena, i, inv, mut)});
    }
    // 70 Recursive AST docs (49 valid, 21 mutated invalid across 3 mutations)
    for (uint32_t i = 0; i < 70; ++i) {
        bool inv = (i % 10 >= 7);
        uint32_t mut = i % 3;
        out.push(TestCase{3, !inv, build_ast_doc(arena, i, inv, mut)});
    }
    return out;
}

} // namespace js2020
