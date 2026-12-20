#!/usr/bin/env python3
"""Compile a dense freight quotation ruleset into structured core Wasm."""

from pathlib import Path
import json
import sys

REGIONS = 144
SERVICE_CLASSES = 72
REQUESTS = 36864


def region_rule(region, service):
    return (
        17 + (region * 19 + service * 23) % 179,
        3 + (region * 13 + service * 7) % 57,
        7 + (region * 31 + service * 11) % 201,
        (region * 17 + service * 29) % 97,
        1 + (region * 11 + service * 17) % 7,
    )


def rules(results, pair):
    code = ["(func $lookup (param $region i32) (param $service i32) (param $weight i32) (param $handling i32)",
            f"   (result {results}) (local $fee i32) (local $band i32)",
            f"   (block $quote (result {results})"]
    for region in reversed(range(REGIONS)):
        code.append(f"     (block $region{region}")
    code.extend(["       (local.get $region)",
                 "       (br_table " + " ".join(f"$region{i}" for i in range(REGIONS)) + " $region0)"])
    for region in range(REGIONS):
        code.append("     )")
        for service in reversed(range(SERVICE_CLASSES)):
            code.append(f"     (block $r{region}s{service}")
        code.extend(["       (local.get $service)",
                     "       (br_table " + " ".join(f"$r{region}s{i}" for i in range(SERVICE_CLASSES))
                     + f" $r{region}s0)"])
        for service in range(SERVICE_CLASSES):
            base, factor, heavy, inspection, bracket = region_rule(region, service)
            code.extend([
                "     )",
                f"       (local.set $fee (i32.add (i32.const {base}) (i32.mul (local.get $weight) (i32.const {factor}))))",
                f"       (if (i32.gt_u (local.get $weight) (i32.const {heavy}))",
                f"         (then (local.set $fee (i32.add (local.get $fee) (i32.const {inspection})))))",
                f"       (local.set $band (i32.const {bracket}))",
                "       (if (i32.and (local.get $handling) (i32.const 1))",
                "         (then (local.set $fee (i32.add (local.get $fee) (i32.mul (local.get $band) (i32.const 37))))))",
            ])
            if pair:
                code.extend(["       (local.get $fee)", "       (local.get $band)"])
            else:
                code.append("       (i32.or (i32.shl (local.get $fee) (i32.const 3)) (local.get $band))")
            code.append("       (br $quote)")
    code.extend(["   )", ")"])
    return code


def builds(tier):
    pair = tier >= 2
    typed = tier == 3
    results = "i32 i32" if pair else "i32"
    code = ["(module"]
    if typed:
        code.append("  (type $quote_type (func (param i32 i32 i32 i32) (result i32 i32)))")
    code.extend(rules(results, pair))
    if typed:
        code.extend([
            "  (func $express (type $quote_type) (param $r i32) (param $s i32) (param $w i32) (param $h i32) (result i32 i32)",
            "    (call $lookup (local.get $r) (local.get $s) (local.get $w) (i32.or (local.get $h) (i32.const 1))))",
            "  (elem declare func $lookup $express)",
        ])
    code.extend([
        "  (func (export \"benchmark\") (result i32)",
        "    (local $order i32) (local $region i32) (local $service i32) (local $weight i32)",
        "    (local $flags i32) (local $fee i32) (local $band i32) (local $digest i32)",
        "    (local.set $digest (i32.const 17))",
        "    (loop $dispatch",
        f"      (local.set $region (i32.rem_u (i32.add (local.get $order) (i32.mul (i32.div_u (local.get $order) (i32.const 127)) (i32.const 53))) (i32.const {REGIONS})))",
        f"      (local.set $service (i32.rem_u (i32.add (i32.mul (local.get $order) (i32.const 31)) (i32.div_u (local.get $order) (i32.const 13))) (i32.const {SERVICE_CLASSES})))",
        "      (local.set $weight (i32.add (i32.const 1) (i32.rem_u (i32.mul (local.get $order) (i32.const 733)) (i32.const 499))))",
        "      (local.set $flags (i32.and (i32.div_u (local.get $order) (i32.const 23)) (i32.const 7)))",
        "      (local.get $region) (local.get $service) (local.get $weight) (local.get $flags)",
    ])
    if typed:
        code.extend([
            "      (if (result (ref $quote_type)) (i32.and (local.get $flags) (i32.const 1))",
            "        (then (ref.func $express)) (else (ref.func $lookup)))",
            "      (call_ref $quote_type)",
        ])
    else:
        code.append("      (call $lookup)")
    if pair:
        code.extend(["      (local.set $band)", "      (local.set $fee)"])
    else:
        code.extend(["      (local.set $fee)", "      (local.set $band (i32.and (local.get $fee) (i32.const 7)))",
                     "      (local.set $fee (i32.shr_u (local.get $fee) (i32.const 3)))"])
    code.extend([
        "      (local.set $digest (i32.rem_u (i32.add (i32.mul (local.get $digest) (i32.const 31)) (local.get $fee)) (i32.const 16777213)))",
        "      (local.set $digest (i32.rem_u (i32.add (i32.mul (local.get $digest) (i32.const 31)) (local.get $band)) (i32.const 16777213)))",
        "      (local.set $order (i32.add (local.get $order) (i32.const 1)))",
        f"      (br_if $dispatch (i32.lt_u (local.get $order) (i32.const {REQUESTS}))))",
        "    (local.get $digest)",
        "  )",
        ")",
    ])
    return "\n".join(code) + "\n"


if __name__ == "__main__":
    metadata = json.loads(Path("meta.json").read_text())
    sys.stdout.write(builds(int(metadata["wasm_version"][0])))
