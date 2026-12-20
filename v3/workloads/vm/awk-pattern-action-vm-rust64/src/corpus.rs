use alloc::format;
use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;
use regex_automata::nfa::thompson::pikevm::PikeVM;

use crate::value::AwkVal;
use crate::vm::{AwkProgram, Op, Pattern, Rule};

pub fn generate_log_records(seed: usize) -> Vec<String> {
    let services = ["auth-api", "edge-gw", "billing", "catalog", "search"];
    let statuses = [200, 200, 200, 201, 204, 400, 404, 500, 502, 503];
    let paths = [
        "/api/v1/login",
        "/api/v2/items/42",
        "/healthz",
        "/api/v2/checkout",
        "/api/v1/search?q=wasm",
    ];

    let mut lines = Vec::with_capacity(96);
    lines.push(String::from("# HEADER: service-telemetry-v1"));
    for i in 0..80 {
        let svc = services[(i * 3 + seed) % services.len()];
        let st = statuses[(i * 7 + seed) % statuses.len()];
        let path = paths[(i * 5 + seed) % paths.len()];
        let lat_tenths = 5 + ((i * 37 + seed * 19) % 450);
        let bytes = 128 + ((i * 113 + seed * 29) % 8192);
        let level = if st >= 500 {
            "ERROR"
        } else if st >= 400 {
            "WARN"
        } else {
            "INFO"
        };
        if i == 18 || i == 54 {
            lines.push(String::from("--- BEGIN_BURST ---"));
        }
        lines.push(format!(
            "2026-12-18T10:{:02}:{:02}Z {} {} {} {}.{}ms path={} bytes={}",
            (i / 6) % 60,
            (i * 3) % 60,
            level,
            svc,
            st,
            lat_tenths / 10,
            lat_tenths % 10,
            path,
            bytes
        ));
        if i == 23 || i == 59 {
            lines.push(String::from("--- END_BURST ---"));
        }
    }
    lines
}

/// Builds an AWK bytecode program equivalent to:
///   BEGIN { total = 0; errs = 0 }
///   /^#/ { next-ignored via pattern }
///   $2 ~ /ERROR|WARN/ && $4 >= 400 { errs++; by_svc[$3 SUBSEP $4] += 1; lat[$3] += $5 }
///   /BEGIN_BURST/, /END_BURST/ { burst_cnt++ }
///   $6 ~ /checkout/ { gsub(/\/api\/v[12]/, "/vX", $6); print $3 ":" $6 ":" $5 }
///   END { for (k in by_svc) print k "=" by_svc[k]; print "SUMMARY:" total ":" errs ":" burst_cnt }
pub fn build_access_log_program() -> AwkProgram {
    let regexes = vec![
        PikeVM::new(r"^(ERROR|WARN)$").unwrap(),         // 0
        PikeVM::new(r"^--- BEGIN_BURST ---$").unwrap(),  // 1
        PikeVM::new(r"^--- END_BURST ---$").unwrap(),    // 2
        PikeVM::new(r"checkout").unwrap(),               // 3
        PikeVM::new(r"/api/v[12]").unwrap(),             // 4
        PikeVM::new(r"^#|^---").unwrap(),                // 5
    ];

    // Var slots: 0=total, 1=errs, 2=burst_cnt, 3=k, 4=tmp
    // Array slots: 0=by_svc, 1=lat, 2=kv_parts
    let rules = vec![
        Rule {
            pattern: Pattern::Begin,
            action: vec![
                Op::PushConst(AwkVal::Num(0.0)),
                Op::StoreVar(0),
                Op::PushConst(AwkVal::Num(0.0)),
                Op::StoreVar(1),
                Op::PushConst(AwkVal::Num(0.0)),
                Op::StoreVar(2),
            ],
        },
        // Count non-comment/non-marker records: !($0 ~ /^#|^---/) { total += 1 }
        Rule {
            pattern: Pattern::Expr(vec![
                Op::PushConst(AwkVal::Num(0.0)),
                Op::LoadField,
                Op::RegexMatch(5),
                Op::Not,
            ]),
            action: vec![
                Op::LoadVar(0),
                Op::PushConst(AwkVal::Num(1.0)),
                Op::Add,
                Op::StoreVar(0),
            ],
        },
        // $2 ~ /^(ERROR|WARN)$/ && $4 >= 400
        Rule {
            pattern: Pattern::Expr(vec![
                Op::PushConst(AwkVal::Num(2.0)),
                Op::LoadField,
                Op::RegexMatch(0),
                Op::JumpIfFalse(9),
                Op::PushConst(AwkVal::Num(4.0)),
                Op::LoadField,
                Op::PushConst(AwkVal::Num(400.0)),
                Op::CmpGe,
                Op::Jump(10),
                Op::PushConst(AwkVal::Num(0.0)),
            ]),
            action: vec![
                // errs += 1
                Op::LoadVar(1),
                Op::PushConst(AwkVal::Num(1.0)),
                Op::Add,
                Op::StoreVar(1),
                // by_svc[$3 SUBSEP $4] += 1
                Op::PushConst(AwkVal::Num(3.0)),
                Op::LoadField,
                Op::PushConst(AwkVal::Num(4.0)),
                Op::LoadField,
                Op::JoinSubsep(2),
                Op::PushConst(AwkVal::Num(1.0)),
                Op::ArrAddAssign(0),
                // lat[$3] += $5 (tests string->float coercion on "12.3ms"!)
                Op::PushConst(AwkVal::Num(3.0)),
                Op::LoadField,
                Op::PushConst(AwkVal::Num(5.0)),
                Op::LoadField,
                Op::ArrAddAssign(1),
            ],
        },
        // Range pattern: /BEGIN_BURST/, /END_BURST/ { burst_cnt += 1 }
        Rule {
            pattern: Pattern::Range { start: 1, end: 2 },
            action: vec![
                Op::LoadVar(2),
                Op::PushConst(AwkVal::Num(1.0)),
                Op::Add,
                Op::StoreVar(2),
            ],
        },
        // $6 ~ /checkout/ { split($7, kv_parts, "="); gsub(/\/api\/v[12]/, "/vX", $6); emit }
        Rule {
            pattern: Pattern::Expr(vec![
                Op::PushConst(AwkVal::Num(6.0)),
                Op::LoadField,
                Op::RegexMatch(3),
            ]),
            action: vec![
                Op::PushConst(AwkVal::Num(7.0)),
                Op::LoadField,
                Op::PushConst(AwkVal::Str(String::from("="))),
                Op::SplitField(2),
                Op::Pop,
                // gsub on $6 -> store back into $6
                Op::PushConst(AwkVal::Num(6.0)),
                Op::PushConst(AwkVal::Num(6.0)),
                Op::LoadField,
                Op::PushConst(AwkVal::Str(String::from("/vX"))),
                Op::GsubVar(4),
                Op::Pop, // discard sub count, keep replaced string
                Op::StoreField,
                // emit $3 ":" $6 ":" kv_parts["2"]
                Op::PushConst(AwkVal::Num(3.0)),
                Op::LoadField,
                Op::PushConst(AwkVal::Str(String::from(":"))),
                Op::Concat,
                Op::PushConst(AwkVal::Num(6.0)),
                Op::LoadField,
                Op::Concat,
                Op::PushConst(AwkVal::Str(String::from(":"))),
                Op::Concat,
                Op::PushConst(AwkVal::Str(String::from("2"))),
                Op::ArrGet(2),
                Op::Concat,
                Op::EmitTop,
            ],
        },
        // END { for (k in by_svc) emit k "=" by_svc[k] "|" lat[...] ; emit SUMMARY }
        Rule {
            pattern: Pattern::End,
            action: vec![
                Op::ForInInit(0),          // 0
                Op::ForInNext(3, 10),      // 1 -> jump to 10 when done
                Op::LoadVar(3),            // 2
                Op::PushConst(AwkVal::Str(String::from("="))), // 3
                Op::Concat,                // 4
                Op::LoadVar(3),            // 5
                Op::ArrGet(0),             // 6
                Op::Concat,                // 7
                Op::EmitTop,               // 8
                Op::Jump(1),               // 9
                // 10: emit lat summary
                Op::ForInInit(1),          // 10
                Op::ForInNext(3, 21),      // 11 -> jump to 21 when done
                Op::PushConst(AwkVal::Str(String::from("LAT:"))), // 12
                Op::LoadVar(3),            // 13
                Op::Concat,                // 14
                Op::PushConst(AwkVal::Str(String::from("="))), // 15
                Op::Concat,                // 16
                Op::LoadVar(3),            // 17
                Op::ArrGet(1),             // 18
                Op::Concat,                // 19
                Op::EmitTop,               // 20
                Op::Jump(11),              // 21 -> wait: 20 is EmitTop, Jump(11) is 21, end is 22!
            ],
        },
    ];

    AwkProgram { regexes, rules }
}
