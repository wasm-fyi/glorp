use alloc::boxed::Box;
use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;
use serde::{Deserialize, Serialize};

use crate::entities::{cidr, parse_ipv4, AttrValue, EntityRecord, EntityUid};
use crate::policy::{ActionConstraint, AuthRequest, Effect, Expr, Policy, ScopeConstraint, VarRef};

#[derive(Serialize, Deserialize)]
pub struct PolicyBundle {
    pub entities: Vec<EntityRecord>,
    pub policies: Vec<Policy>,
}

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn make_entity(
    ty: &str,
    id: &str,
    attrs: Vec<(&str, AttrValue)>,
    parents: Vec<(&str, &str)>,
) -> EntityRecord {
    let mut map = BTreeMap::new();
    for (k, v) in attrs {
        map.insert(String::from(k), v);
    }
    EntityRecord {
        uid: EntityUid::new(ty, id),
        attrs: map,
        parents: parents.into_iter().map(|(t, i)| EntityUid::new(t, i)).collect(),
    }
}

pub fn build_bundle_json() -> String {
    let mut entities = Vec::new();

    // Organizations & Departments & Teams (DAG hierarchy)
    entities.push(make_entity("Org", "acme", vec![], vec![]));
    entities.push(make_entity("Org", "globex", vec![], vec![]));

    entities.push(make_entity("Dept", "eng", vec![], vec![("Org", "acme")]));
    entities.push(make_entity("Dept", "sec", vec![], vec![("Org", "acme")]));
    entities.push(make_entity("Dept", "ops", vec![], vec![("Org", "globex")]));

    entities.push(make_entity("Team", "edge-core", vec![], vec![("Dept", "eng")]));
    entities.push(make_entity("Team", "appsec", vec![], vec![("Dept", "sec"), ("Dept", "eng")]));
    entities.push(make_entity("Team", "sre-oncall", vec![], vec![("Dept", "eng")]));
    entities.push(make_entity("Team", "partner-ro", vec![], vec![("Dept", "ops")]));

    // Users
    entities.push(make_entity(
        "User",
        "alice",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "acme"))),
            ("clearance", AttrValue::Long(4)),
            ("suspended", AttrValue::Bool(false)),
            ("roles", AttrValue::Set(vec![AttrValue::Str(String::from("deployer")), AttrValue::Str(String::from("reviewer"))])),
        ],
        vec![("Team", "edge-core")],
    ));
    entities.push(make_entity(
        "User",
        "bob",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "acme"))),
            ("clearance", AttrValue::Long(3)),
            ("suspended", AttrValue::Bool(false)),
            ("roles", AttrValue::Set(vec![AttrValue::Str(String::from("viewer"))])),
        ],
        vec![("Team", "edge-core"), ("Team", "sre-oncall")],
    ));
    entities.push(make_entity(
        "User",
        "carol",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "acme"))),
            ("clearance", AttrValue::Long(5)),
            ("suspended", AttrValue::Bool(false)),
            ("roles", AttrValue::Set(vec![AttrValue::Str(String::from("sec-auditor")), AttrValue::Str(String::from("deployer"))])),
        ],
        vec![("Team", "appsec")],
    ));
    entities.push(make_entity(
        "User",
        "dave",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "acme"))),
            ("clearance", AttrValue::Long(5)),
            ("suspended", AttrValue::Bool(true)),
            ("roles", AttrValue::Set(vec![AttrValue::Str(String::from("admin"))])),
        ],
        vec![("Team", "sre-oncall")],
    ));
    entities.push(make_entity(
        "User",
        "eve",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "globex"))),
            ("clearance", AttrValue::Long(4)),
            ("suspended", AttrValue::Bool(false)),
            ("roles", AttrValue::Set(vec![AttrValue::Str(String::from("deployer"))])),
        ],
        vec![("Team", "partner-ro")],
    ));

    // Tenants & Environments
    entities.push(make_entity("Tenant", "acme", vec![], vec![]));
    entities.push(make_entity("Tenant", "globex", vec![], vec![]));
    entities.push(make_entity("Env", "staging", vec![], vec![("Tenant", "acme")]));
    entities.push(make_entity("Env", "prod", vec![], vec![("Tenant", "acme")]));
    entities.push(make_entity("Env", "globex-prod", vec![], vec![("Tenant", "globex")]));

    // Action Groups & Actions
    entities.push(make_entity("ActionGroup", "ReadActions", vec![], vec![]));
    entities.push(make_entity("ActionGroup", "WriteActions", vec![], vec![]));
    entities.push(make_entity("Action", "GetConfig", vec![], vec![("ActionGroup", "ReadActions")]));
    entities.push(make_entity("Action", "ListMetrics", vec![], vec![("ActionGroup", "ReadActions")]));
    entities.push(make_entity("Action", "DeployWorker", vec![], vec![("ActionGroup", "WriteActions")]));
    entities.push(make_entity("Action", "RotateSecret", vec![], vec![("ActionGroup", "WriteActions")]));

    // Resources
    entities.push(make_entity(
        "Worker",
        "cdn-edge-1",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "acme"))),
            ("owner", AttrValue::Entity(EntityUid::new("User", "alice"))),
            ("min_clearance", AttrValue::Long(2)),
            ("sensitive", AttrValue::Bool(false)),
        ],
        vec![("Env", "staging")],
    ));
    entities.push(make_entity(
        "Worker",
        "auth-gateway",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "acme"))),
            ("owner", AttrValue::Entity(EntityUid::new("User", "carol"))),
            ("min_clearance", AttrValue::Long(4)),
            ("sensitive", AttrValue::Bool(true)),
        ],
        vec![("Env", "prod")],
    ));
    entities.push(make_entity(
        "Secret",
        "jwt-signing-key",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "acme"))),
            ("owner", AttrValue::Entity(EntityUid::new("User", "carol"))),
            ("min_clearance", AttrValue::Long(5)),
            ("sensitive", AttrValue::Bool(true)),
        ],
        vec![("Env", "prod")],
    ));
    entities.push(make_entity(
        "Worker",
        "partner-ingest",
        vec![
            ("tenant", AttrValue::Entity(EntityUid::new("Tenant", "globex"))),
            ("owner", AttrValue::Entity(EntityUid::new("User", "eve"))),
            ("min_clearance", AttrValue::Long(3)),
            ("sensitive", AttrValue::Bool(false)),
        ],
        vec![("Env", "globex-prod")],
    ));

    // Policies
    let policies = vec![
        // P0: Org members can read non-sensitive resources inside their clearance
        Policy {
            id: String::from("permit-org-read"),
            effect: Effect::Permit,
            principal: ScopeConstraint::IsIn(String::from("User"), EntityUid::new("Org", "acme")),
            action: ActionConstraint::In(vec![EntityUid::new("ActionGroup", "ReadActions")]),
            resource: ScopeConstraint::Any,
            when: Some(Expr::Le(
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Resource)), String::from("min_clearance"))),
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Principal)), String::from("clearance"))),
            )),
            unless: Some(Expr::GetAttr(Box::new(Expr::Var(VarRef::Resource)), String::from("sensitive"))),
        },
        // P1: Resource owner can deploy/read their own Worker
        Policy {
            id: String::from("permit-owner-worker"),
            effect: Effect::Permit,
            principal: ScopeConstraint::Is(String::from("User")),
            action: ActionConstraint::In(vec![
                EntityUid::new("ActionGroup", "ReadActions"),
                EntityUid::new("Action", "DeployWorker"),
            ]),
            resource: ScopeConstraint::Is(String::from("Worker")),
            when: Some(Expr::Eq(
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Resource)), String::from("owner"))),
                Box::new(Expr::Var(VarRef::Principal)),
            )),
            unless: None,
        },
        // P2: Deployers in Dept::"eng" can deploy Workers in Env::"staging"
        Policy {
            id: String::from("permit-eng-staging-deploy"),
            effect: Effect::Permit,
            principal: ScopeConstraint::IsIn(String::from("User"), EntityUid::new("Dept", "eng")),
            action: ActionConstraint::Eq(EntityUid::new("Action", "DeployWorker")),
            resource: ScopeConstraint::IsIn(String::from("Worker"), EntityUid::new("Env", "staging")),
            when: Some(Expr::Contains(
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Principal)), String::from("roles"))),
                Box::new(Expr::Literal(AttrValue::Str(String::from("deployer")))),
            )),
            unless: None,
        },
        // P3: Security team can rotate secrets with clearance >= 5
        Policy {
            id: String::from("permit-sec-rotate"),
            effect: Effect::Permit,
            principal: ScopeConstraint::IsIn(String::from("User"), EntityUid::new("Dept", "sec")),
            action: ActionConstraint::In(vec![
                EntityUid::new("ActionGroup", "ReadActions"),
                EntityUid::new("Action", "RotateSecret"),
            ]),
            resource: ScopeConstraint::Is(String::from("Secret")),
            when: Some(Expr::Le(
                Box::new(Expr::Literal(AttrValue::Long(5))),
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Principal)), String::from("clearance"))),
            )),
            unless: None,
        },
        // P4: SRE on-call break-glass permit in prod when incident_id exists & MFA active
        Policy {
            id: String::from("permit-sre-breakglass"),
            effect: Effect::Permit,
            principal: ScopeConstraint::IsIn(String::from("User"), EntityUid::new("Team", "sre-oncall")),
            action: ActionConstraint::In(vec![
                EntityUid::new("ActionGroup", "ReadActions"),
                EntityUid::new("Action", "DeployWorker"),
            ]),
            resource: ScopeConstraint::In(EntityUid::new("Env", "prod")),
            when: Some(Expr::And(
                Box::new(Expr::HasAttr(Box::new(Expr::Var(VarRef::Context)), String::from("incident_id"))),
                Box::new(Expr::Eq(
                    Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Context)), String::from("mfa"))),
                    Box::new(Expr::Literal(AttrValue::Bool(true))),
                )),
            )),
            unless: None,
        },
        // P5: FORBID any suspended principal unconditionally
        Policy {
            id: String::from("forbid-suspended"),
            effect: Effect::Forbid,
            principal: ScopeConstraint::Is(String::from("User")),
            action: ActionConstraint::Any,
            resource: ScopeConstraint::Any,
            when: Some(Expr::Eq(
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Principal)), String::from("suspended"))),
                Box::new(Expr::Literal(AttrValue::Bool(true))),
            )),
            unless: None,
        },
        // P6: FORBID cross-tenant access (principal.tenant != resource.tenant)
        Policy {
            id: String::from("forbid-cross-tenant"),
            effect: Effect::Forbid,
            principal: ScopeConstraint::Is(String::from("User")),
            action: ActionConstraint::Any,
            resource: ScopeConstraint::Any,
            when: Some(Expr::Not(Box::new(Expr::Eq(
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Principal)), String::from("tenant"))),
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Resource)), String::from("tenant"))),
            )))),
            unless: None,
        },
        // P7: FORBID write actions in prod unless MFA && corporate CIDR 10.0.0.0/8
        Policy {
            id: String::from("forbid-prod-write-untrusted"),
            effect: Effect::Forbid,
            principal: ScopeConstraint::Any,
            action: ActionConstraint::In(vec![EntityUid::new("ActionGroup", "WriteActions")]),
            resource: ScopeConstraint::In(EntityUid::new("Env", "prod")),
            when: None,
            unless: Some(Expr::And(
                Box::new(Expr::Eq(
                    Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Context)), String::from("mfa"))),
                    Box::new(Expr::Literal(AttrValue::Bool(true))),
                )),
                Box::new(Expr::IpInRange(
                    Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Context)), String::from("src_ip"))),
                    Box::new(Expr::Literal(cidr("10.0.0.0", 8))),
                )),
            )),
        },
        // P8: FORBID high-risk requests (risk_score >= 80, i.e. !(risk_score < 80))
        Policy {
            id: String::from("forbid-high-risk"),
            effect: Effect::Forbid,
            principal: ScopeConstraint::Any,
            action: ActionConstraint::Any,
            resource: ScopeConstraint::Any,
            when: Some(Expr::Not(Box::new(Expr::Lt(
                Box::new(Expr::GetAttr(Box::new(Expr::Var(VarRef::Context)), String::from("risk_score"))),
                Box::new(Expr::Literal(AttrValue::Long(80))),
            )))),
            unless: None,
        },
    ];

    let bundle = PolicyBundle { entities, policies };
    serde_json::to_string(&bundle).unwrap_or_default()
}

pub fn make_context(mfa: bool, ip: &str, risk: i64, incident: Option<&str>) -> BTreeMap<String, AttrValue> {
    let mut ctx = BTreeMap::new();
    ctx.insert(String::from("mfa"), AttrValue::Bool(mfa));
    ctx.insert(
        String::from("src_ip"),
        AttrValue::IpAddr(parse_ipv4(ip).unwrap_or(0)),
    );
    ctx.insert(String::from("risk_score"), AttrValue::Long(risk));
    if let Some(inc) = incident {
        ctx.insert(String::from("incident_id"), AttrValue::Str(String::from(inc)));
    }
    ctx
}

pub fn generate_requests(rng: &mut u64, count: usize) -> Vec<AuthRequest> {
    const USERS: [&str; 5] = ["alice", "bob", "carol", "dave", "eve"];
    const ACTIONS: [&str; 4] = ["GetConfig", "ListMetrics", "DeployWorker", "RotateSecret"];
    const RESOURCES: [(&str, &str); 4] = [
        ("Worker", "cdn-edge-1"),
        ("Worker", "auth-gateway"),
        ("Secret", "jwt-signing-key"),
        ("Worker", "partner-ingest"),
    ];
    const IPS: [&str; 4] = ["10.24.8.15", "10.120.4.99", "192.168.1.40", "203.0.113.7"];

    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        let u = USERS[(splitmix64(rng) as usize) % USERS.len()];
        let a = ACTIONS[(splitmix64(rng) as usize) % ACTIONS.len()];
        let (rt, ri) = RESOURCES[(splitmix64(rng) as usize) % RESOURCES.len()];
        let ip = IPS[(splitmix64(rng) as usize) % IPS.len()];
        let mfa = (splitmix64(rng) & 1) == 0;
        let risk = (splitmix64(rng) % 100) as i64;
        let inc = if (splitmix64(rng) & 3) == 0 {
            Some("INC-4242")
        } else {
            None
        };
        out.push(AuthRequest {
            principal: EntityUid::new("User", u),
            action: EntityUid::new("Action", a),
            resource: EntityUid::new(rt, ri),
            context: make_context(mfa, ip, risk, inc),
        });
    }
    out
}
