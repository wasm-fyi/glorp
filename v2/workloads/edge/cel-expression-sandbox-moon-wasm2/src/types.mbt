// Static CEL Type Checker & Envoy / Kubernetes Protobuf-style Schema Registry

priv suberror CelTypeError {
  UnknownIdentifier(String)
  UnknownField(String, String)
  BadOperator(String)
  BadCall(String)
}

priv struct TypeRegistry {
  schemas : @hashmap.HashMap[String, @hashmap.HashMap[String, CelType]]
}

fn TypeRegistry::new() -> TypeRegistry {
  let reg : TypeRegistry = { schemas: @hashmap.new(capacity=16) }

  // Envoy HTTP Request / Connection / JWT schemas
  let req = @hashmap.new(capacity=16)
  req.set("method", TString)
  req.set("path", TString)
  req.set("host", TString)
  req.set("scheme", TString)
  req.set("protocol", TString)
  req.set("headers", TMap(TString, TString))
  req.set("query", TMap(TString, TString))
  req.set("body_size", TInt)
  req.set("time", TTimestamp)
  req.set("timeout", TDuration)
  req.set("auth", TMessage("EnvoyAuth"))
  reg.set_schema("EnvoyRequest", req)

  let auth = @hashmap.new(capacity=8)
  auth.set("principal", TString)
  auth.set("issuer", TString)
  auth.set("audiences", TList(TString))
  auth.set("claims", TMap(TString, TDyn))
  auth.set("exp", TTimestamp)
  auth.set("scopes", TList(TString))
  reg.set_schema("EnvoyAuth", auth)

  let peer = @hashmap.new(capacity=8)
  peer.set("address", TString)
  peer.set("port", TInt)
  peer.set("tls", TBool)
  peer.set("sni", TString)
  peer.set("spiffe_id", TString)
  peer.set("asn", TInt)
  reg.set_schema("EnvoyPeer", peer)

  let route = @hashmap.new(capacity=8)
  route.set("cluster", TString)
  route.set("rate_limit", TInt)
  route.set("current_rps", TInt)
  route.set("canary_weight", TDouble)
  route.set("tags", TList(TString))
  reg.set_schema("EnvoyRoute", route)

  // Kubernetes ValidatingAdmissionPolicy schemas
  let k8s_req = @hashmap.new(capacity=16)
  k8s_req.set("operation", TString)
  k8s_req.set("namespace", TString)
  k8s_req.set("name", TString)
  k8s_req.set("kind", TString)
  k8s_req.set("dryRun", TBool)
  k8s_req.set("userInfo", TMessage("K8sUserInfo"))
  reg.set_schema("K8sAdmissionRequest", k8s_req)

  let uinfo = @hashmap.new(capacity=8)
  uinfo.set("username", TString)
  uinfo.set("groups", TList(TString))
  uinfo.set("uid", TString)
  reg.set_schema("K8sUserInfo", uinfo)

  let meta = @hashmap.new(capacity=8)
  meta.set("name", TString)
  meta.set("namespace", TString)
  meta.set("labels", TMap(TString, TString))
  meta.set("annotations", TMap(TString, TString))
  meta.set("generation", TInt)
  reg.set_schema("K8sObjectMeta", meta)

  let sec = @hashmap.new(capacity=8)
  sec.set("privileged", TBool)
  sec.set("runAsNonRoot", TBool)
  sec.set("runAsUser", TInt)
  sec.set("readOnlyRootFilesystem", TBool)
  sec.set("allowPrivilegeEscalation", TBool)
  sec.set("capabilities_drop", TList(TString))
  reg.set_schema("K8sSecurityContext", sec)

  let res = @hashmap.new(capacity=8)
  res.set("cpu_millis", TInt)
  res.set("memory_mib", TInt)
  res.set("ephemeral_mib", TInt)
  reg.set_schema("K8sResources", res)

  let ctr = @hashmap.new(capacity=12)
  ctr.set("name", TString)
  ctr.set("image", TString)
  ctr.set("imagePullPolicy", TString)
  ctr.set("ports", TList(TInt))
  ctr.set("env", TMap(TString, TString))
  ctr.set("securityContext", TMessage("K8sSecurityContext"))
  ctr.set("requests", TMessage("K8sResources"))
  ctr.set("limits", TMessage("K8sResources"))
  reg.set_schema("K8sContainer", ctr)

  let spec = @hashmap.new(capacity=12)
  spec.set("replicas", TInt)
  spec.set("serviceAccountName", TString)
  spec.set("hostNetwork", TBool)
  spec.set("hostPID", TBool)
  spec.set("automountServiceAccountToken", TBool)
  spec.set("priorityClassName", TString)
  spec.set("containers", TList(TMessage("K8sContainer")))
  spec.set("initContainers", TList(TMessage("K8sContainer")))
  spec.set("tolerations", TList(TString))
  reg.set_schema("K8sPodSpec", spec)

  let obj = @hashmap.new(capacity=8)
  obj.set("apiVersion", TString)
  obj.set("kind", TString)
  obj.set("metadata", TMessage("K8sObjectMeta"))
  obj.set("spec", TMessage("K8sPodSpec"))
  obj.set("tls_hosts", TList(TString))
  obj.set("allowed_cidrs", TList(TString))
  reg.set_schema("K8sObject", obj)

  let verdict = @hashmap.new(capacity=8)
  verdict.set("allowed", TBool)
  verdict.set("reason", TString)
  verdict.set("score", TInt)
  reg.set_schema("PolicyVerdict", verdict)

  reg
}

fn TypeRegistry::set_schema(
  self : TypeRegistry,
  name : String,
  fields : @hashmap.HashMap[String, CelType],
) -> Unit {
  self.schemas.set(name, fields)
}

fn TypeRegistry::lookup_field(
  self : TypeRegistry,
  schema : String,
  field : String,
) -> CelType? {
  match self.schemas.get(schema) {
    Some(fields) => fields.get(field)
    None => None
  }
}

priv struct TypeScope {
  bindings : @hashmap.HashMap[String, CelType]
  parent : TypeScope?
}

fn TypeScope::root_envoy() -> TypeScope {
  let m = @hashmap.new(capacity=8)
  m.set("request", TMessage("EnvoyRequest"))
  m.set("source", TMessage("EnvoyPeer"))
  m.set("destination", TMessage("EnvoyPeer"))
  m.set("route", TMessage("EnvoyRoute"))
  m.set("now", TTimestamp)
  m.set("allowed_cidrs", TList(TString))
  m.set("blocked_asns", TList(TInt))
  { bindings: m, parent: None }
}

fn TypeScope::root_k8s() -> TypeScope {
  let m = @hashmap.new(capacity=8)
  m.set("request", TMessage("K8sAdmissionRequest"))
  m.set("object", TMessage("K8sObject"))
  m.set("oldObject", TMessage("K8sObject"))
  m.set("params", TMap(TString, TDyn))
  m.set("allowed_registries", TList(TString))
  m.set("restricted_namespaces", TList(TString))
  { bindings: m, parent: None }
}

fn TypeScope::child(self : TypeScope, name : String, ty : CelType) -> TypeScope {
  let m = @hashmap.new(capacity=4)
  m.set(name, ty)
  { bindings: m, parent: Some(self) }
}

fn TypeScope::lookup(self : TypeScope, name : String) -> CelType? {
  match self.bindings.get(name) {
    Some(t) => Some(t)
    None =>
      match self.parent {
        Some(p) => p.lookup(name)
        None => None
      }
  }
}

fn count_ast_nodes(e : CelExpr) -> Int {
  match e {
    ELitNull | ELitBool(_) | ELitInt(_) | ELitUint(_) | ELitDouble(_)
    | ELitString(_) | ELitBytes(_) | EIdent(_) => 1
    EUnary(_, inner) => 1 + count_ast_nodes(inner)
    EBinary(_, l, r) => 1 + count_ast_nodes(l) + count_ast_nodes(r)
    ETernary(c, t, f) => 1 + count_ast_nodes(c) + count_ast_nodes(t) + count_ast_nodes(f)
    ESelect(t, _, _) => 1 + count_ast_nodes(t)
    EIndex(t, idx) => 1 + count_ast_nodes(t) + count_ast_nodes(idx)
    ECall(_, args) => {
      let mut n = 1
      for i = 0; i < args.length(); i = i + 1 {
        n = n + count_ast_nodes(args[i])
      }
      n
    }
    EMethodCall(t, _, args) => {
      let mut n = 1 + count_ast_nodes(t)
      for i = 0; i < args.length(); i = i + 1 {
        n = n + count_ast_nodes(args[i])
      }
      n
    }
    EList(elems) => {
      let mut n = 1
      for i = 0; i < elems.length(); i = i + 1 {
        n = n + count_ast_nodes(elems[i])
      }
      n
    }
    EMap(pairs) => {
      let mut n = 1
      for i = 0; i < pairs.length(); i = i + 1 {
        let (k, v) = pairs[i]
        n = n + count_ast_nodes(k) + count_ast_nodes(v)
      }
      n
    }
    EMessage(_, fields) => {
      let mut n = 1
      for i = 0; i < fields.length(); i = i + 1 {
        let (_, v) = fields[i]
        n = n + count_ast_nodes(v)
      }
      n
    }
    EComprehension(_, rng, _, p, opt) => {
      let mut n = 1 + count_ast_nodes(rng) + count_ast_nodes(p)
      match opt {
        Some(t) => n = n + count_ast_nodes(t)
        None => ()
      }
      n
    }
  }
}

fn typecheck_expr(
  reg : TypeRegistry,
  scope : TypeScope,
  e : CelExpr,
) -> CelType raise CelTypeError {
  match e {
    ELitNull => TNull
    ELitBool(_) => TBool
    ELitInt(_) => TInt
    ELitUint(_) => TUint
    ELitDouble(_) => TDouble
    ELitString(_) => TString
    ELitBytes(_) => TBytes
    EIdent(name) =>
      match scope.lookup(name) {
        Some(t) => t
        None => raise UnknownIdentifier(name)
      }
    EUnary(OpNot, inner) => {
      let t = typecheck_expr(reg, scope, inner)
      if !t.is_assignable(TBool) {
        raise BadOperator("! requires bool")
      }
      TBool
    }
    EUnary(OpNeg, inner) => {
      let t = typecheck_expr(reg, scope, inner)
      match t {
        TInt | TDouble | TDyn => t
        _ => raise BadOperator("unary - requires int or double")
      }
    }
    EBinary(op, l, r) => {
      let lt = typecheck_expr(reg, scope, l)
      let rt = typecheck_expr(reg, scope, r)
      match op {
        OpOr | OpAnd => {
          if !lt.is_assignable(TBool) || !rt.is_assignable(TBool) {
            raise BadOperator("logical op requires bool")
          }
          TBool
        }
        OpEq | OpNe | OpLt | OpLe | OpGt | OpGe | OpIn => TBool
        OpAdd =>
          match (lt, rt) {
            (TInt, TInt) => TInt
            (TUint, TUint) => TUint
            (TDouble, TDouble) => TDouble
            (TString, TString) => TString
            (TBytes, TBytes) => TBytes
            (TTimestamp, TDuration) | (TDuration, TTimestamp) => TTimestamp
            (TDuration, TDuration) => TDuration
            (TList(a), TList(_)) => TList(a)
            (TDyn, _) | (_, TDyn) => TDyn
            _ => raise BadOperator("+ overload mismatch")
          }
        OpSub =>
          match (lt, rt) {
            (TInt, TInt) => TInt
            (TUint, TUint) => TUint
            (TDouble, TDouble) => TDouble
            (TTimestamp, TDuration) => TTimestamp
            (TTimestamp, TTimestamp) => TDuration
            (TDuration, TDuration) => TDuration
            (TDyn, _) | (_, TDyn) => TDyn
            _ => raise BadOperator("- overload mismatch")
          }
        OpMul | OpDiv | OpMod =>
          match (lt, rt) {
            (TInt, TInt) => TInt
            (TUint, TUint) => TUint
            (TDouble, TDouble) => TDouble
            (TDyn, _) | (_, TDyn) => TDyn
            _ => raise BadOperator("arithmetic overload mismatch")
          }
      }
    }
    ETernary(c, t, f) => {
      let ct = typecheck_expr(reg, scope, c)
      if !ct.is_assignable(TBool) {
        raise BadOperator("ternary condition must be bool")
      }
      let tt = typecheck_expr(reg, scope, t)
      let ft = typecheck_expr(reg, scope, f)
      if tt.is_assignable(ft) {
        ft
      } else if ft.is_assignable(tt) {
        tt
      } else {
        TDyn
      }
    }
    ESelect(target, field, test_only) => {
      let tt = typecheck_expr(reg, scope, target)
      if test_only {
        return TBool
      }
      match tt {
        TMessage(schema) =>
          match reg.lookup_field(schema, field) {
            Some(ft) => ft
            None => TDyn // allow runtime optional/error-trap probe fields
          }
        TMap(_, vt) => vt
        TDyn => TDyn
        _ => raise UnknownField("primitive", field)
      }
    }
    EIndex(target, idx) => {
      let tt = typecheck_expr(reg, scope, target)
      let _ = typecheck_expr(reg, scope, idx)
      match tt {
        TList(elem) => elem
        TMap(_, vt) => vt
        TDyn => TDyn
        _ => raise BadOperator("index target must be list or map")
      }
    }
    ECall(name, args) => {
      for i = 0; i < args.length(); i = i + 1 {
        let _ = typecheck_expr(reg, scope, args[i])
      }
      match name {
        "size" | "int" | "semverCompare" | "base64DecodeLen" => TInt
        "uint" => TUint
        "double" => TDouble
        "string" => TString
        "bool" | "cidrContains" | "matches" => TBool
        "duration" => TDuration
        "timestamp" => TTimestamp
        _ => TDyn
      }
    }
    EMethodCall(target, name, args) => {
      let _ = typecheck_expr(reg, scope, target)
      for i = 0; i < args.length(); i = i + 1 {
        let _ = typecheck_expr(reg, scope, args[i])
      }
      match name {
        "startsWith" | "endsWith" | "contains" | "matches" | "cidrContains" => TBool
        "size" | "indexOf" | "getHours" | "getDayOfWeek" | "getSeconds" => TInt
        "lowerAscii" | "upperAscii" | "trim" | "replace" | "substring" | "join" => TString
        "split" => TList(TString)
        _ => TDyn
      }
    }
    EList(elems) => {
      let mut elem_ty = TDyn
      for i = 0; i < elems.length(); i = i + 1 {
        let et = typecheck_expr(reg, scope, elems[i])
        if i == 0 {
          elem_ty = et
        } else if !et.is_assignable(elem_ty) {
          elem_ty = TDyn
        }
      }
      TList(elem_ty)
    }
    EMap(pairs) => {
      let mut kt = TDyn
      let mut vt = TDyn
      for i = 0; i < pairs.length(); i = i + 1 {
        let (k, v) = pairs[i]
        let ck = typecheck_expr(reg, scope, k)
        let cv = typecheck_expr(reg, scope, v)
        if i == 0 {
          kt = ck
          vt = cv
        }
      }
      TMap(kt, vt)
    }
    EMessage(schema, fields) => {
      for i = 0; i < fields.length(); i = i + 1 {
        let (_, fv) = fields[i]
        let _ = typecheck_expr(reg, scope, fv)
      }
      TMessage(schema)
    }
    EComprehension(kind, rng, vname, body, opt) => {
      let rt = typecheck_expr(reg, scope, rng)
      let elem_ty = match rt {
        TList(et) => et
        TMap(kt, _) => kt
        _ => TDyn
      }
      let inner = scope.child(vname, elem_ty)
      let bt = typecheck_expr(reg, inner, body)
      match kind {
        CompAll | CompExists | CompExistsOne => TBool
        CompFilter => TList(elem_ty)
        CompMap =>
          match opt {
            Some(tf) => TList(typecheck_expr(reg, inner, tf))
            None => TList(bt)
          }
      }
    }
  }
}
