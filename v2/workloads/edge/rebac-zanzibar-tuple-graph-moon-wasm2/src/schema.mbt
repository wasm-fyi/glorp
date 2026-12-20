// Multi-tenant enterprise Zanzibar Namespace Schema (Drive + IAM + Git + Prod Deploy)

pub fn build_enterprise_schema() -> Schema {
  let namespaces : @hashmap.HashMap[String, NamespaceConfig] = @hashmap.HashMap([])

  // 1. organization namespace
  let org_rels : @hashmap.HashMap[String, UsersetRewrite] = @hashmap.HashMap([])
  org_rels.set("admin", This)
  org_rels.set("security_auditor", This)
  org_rels.set("billing_admin", This)
  org_rels.set("member", This)
  org_rels.set("suspended", This)
  org_rels.set(
    "active_member",
    Exclusion(
      Union([ComputedUserset("admin"), ComputedUserset("member")]),
      ComputedUserset("suspended"),
    ),
  )
  org_rels.set(
    "can_audit",
    Exclusion(
      Union([ComputedUserset("security_auditor"), ComputedUserset("admin")]),
      ComputedUserset("suspended"),
    ),
  )
  namespaces.set("organization", { name: "organization", relations: org_rels })

  // 2. team namespace (supports nested parent_team + cyclic group memberships)
  let team_rels : @hashmap.HashMap[String, UsersetRewrite] = @hashmap.HashMap([])
  team_rels.set("org", This)
  team_rels.set("parent_team", This)
  team_rels.set("lead", This)
  team_rels.set("member", This)
  team_rels.set(
    "effective_member",
    Union([
      This,
      ComputedUserset("lead"),
      ComputedUserset("member"),
      TupleToUserset("parent_team", "effective_member"),
    ]),
  )
  team_rels.set(
    "active_member",
    Intersection([
      ComputedUserset("effective_member"),
      TupleToUserset("org", "active_member"),
    ]),
  )
  team_rels.set(
    "can_manage",
    Exclusion(
      Union([
        ComputedUserset("lead"),
        TupleToUserset("org", "admin"),
        TupleToUserset("parent_team", "can_manage"),
      ]),
      TupleToUserset("org", "suspended"),
    ),
  )
  namespaces.set("team", { name: "team", relations: team_rels })

  // 3. folder namespace (recursive hierarchy + org inheritance + suspension exclusion)
  let folder_rels : @hashmap.HashMap[String, UsersetRewrite] = @hashmap.HashMap([])
  folder_rels.set("org", This)
  folder_rels.set("parent", This)
  folder_rels.set("owner", This)
  folder_rels.set("editor", This)
  folder_rels.set("viewer", This)
  folder_rels.set("banned", This)
  folder_rels.set(
    "effective_owner",
    Union([
      ComputedUserset("owner"),
      TupleToUserset("parent", "effective_owner"),
      TupleToUserset("org", "admin"),
    ]),
  )
  folder_rels.set(
    "effective_editor",
    Exclusion(
      Union([
        ComputedUserset("effective_owner"),
        ComputedUserset("editor"),
        TupleToUserset("parent", "effective_editor"),
      ]),
      Union([
        ComputedUserset("banned"),
        TupleToUserset("org", "suspended"),
      ]),
    ),
  )
  folder_rels.set(
    "effective_viewer",
    Exclusion(
      Union([
        ComputedUserset("effective_editor"),
        ComputedUserset("viewer"),
        TupleToUserset("parent", "effective_viewer"),
        TupleToUserset("org", "can_audit"),
      ]),
      Union([
        ComputedUserset("banned"),
        TupleToUserset("org", "suspended"),
      ]),
    ),
  )
  namespaces.set("folder", { name: "folder", relations: folder_rels })

  // 4. document namespace (inherits from folder, enforces clearance intersection & blocklist exclusion)
  let doc_rels : @hashmap.HashMap[String, UsersetRewrite] = @hashmap.HashMap([])
  doc_rels.set("folder", This)
  doc_rels.set("owner", This)
  doc_rels.set("editor", This)
  doc_rels.set("commenter", This)
  doc_rels.set("viewer", This)
  doc_rels.set("blocked", This)
  doc_rels.set("clearance_holder", This)
  doc_rels.set(
    "can_edit",
    Exclusion(
      Union([
        ComputedUserset("owner"),
        ComputedUserset("editor"),
        TupleToUserset("folder", "effective_editor"),
      ]),
      ComputedUserset("blocked"),
    ),
  )
  doc_rels.set(
    "can_comment",
    Exclusion(
      Union([
        ComputedUserset("can_edit"),
        ComputedUserset("commenter"),
        TupleToUserset("folder", "effective_viewer"),
      ]),
      ComputedUserset("blocked"),
    ),
  )
  doc_rels.set(
    "can_view",
    Exclusion(
      Union([
        ComputedUserset("can_comment"),
        ComputedUserset("viewer"),
      ]),
      ComputedUserset("blocked"),
    ),
  )
  doc_rels.set(
    "can_view_confidential",
    Intersection([
      ComputedUserset("can_view"),
      Union([
        ComputedUserset("clearance_holder"),
        ComputedUserset("owner"),
        TupleToUserset("folder", "effective_owner"),
      ]),
    ]),
  )
  doc_rels.set(
    "can_share",
    Intersection([
      ComputedUserset("can_edit"),
      TupleToUserset("folder", "effective_editor"),
    ]),
  )
  namespaces.set("document", { name: "document", relations: doc_rels })

  // 5. repository namespace (code review & protected branch merge intersection)
  let repo_rels : @hashmap.HashMap[String, UsersetRewrite] = @hashmap.HashMap([])
  repo_rels.set("org", This)
  repo_rels.set("owning_team", This)
  repo_rels.set("maintainer", This)
  repo_rels.set("committer", This)
  repo_rels.set("triager", This)
  repo_rels.set("reader", This)
  repo_rels.set("release_approver", This)
  repo_rels.set(
    "can_push",
    Intersection([
      Union([
        ComputedUserset("maintainer"),
        ComputedUserset("committer"),
        TupleToUserset("owning_team", "effective_member"),
      ]),
      TupleToUserset("org", "active_member"),
    ]),
  )
  repo_rels.set(
    "can_merge_protected",
    Intersection([
      ComputedUserset("can_push"),
      Union([
        ComputedUserset("maintainer"),
        ComputedUserset("release_approver"),
        TupleToUserset("owning_team", "can_manage"),
      ]),
    ]),
  )
  repo_rels.set(
    "can_read",
    Exclusion(
      Union([
        ComputedUserset("can_push"),
        ComputedUserset("triager"),
        ComputedUserset("reader"),
        TupleToUserset("org", "can_audit"),
      ]),
      TupleToUserset("org", "suspended"),
    ),
  )
  namespaces.set("repository", { name: "repository", relations: repo_rels })

  // 6. service namespace (production deployment authorization)
  let svc_rels : @hashmap.HashMap[String, UsersetRewrite] = @hashmap.HashMap([])
  svc_rels.set("org", This)
  svc_rels.set("owning_team", This)
  svc_rels.set("repo", This)
  svc_rels.set("oncall", This)
  svc_rels.set("deployer", This)
  svc_rels.set("prod_approved", This)
  svc_rels.set(
    "can_deploy_staging",
    Intersection([
      Union([
        ComputedUserset("deployer"),
        ComputedUserset("oncall"),
        TupleToUserset("owning_team", "effective_member"),
        TupleToUserset("repo", "can_push"),
      ]),
      TupleToUserset("org", "active_member"),
    ]),
  )
  svc_rels.set(
    "can_deploy_prod",
    Intersection([
      ComputedUserset("can_deploy_staging"),
      Union([
        ComputedUserset("prod_approved"),
        TupleToUserset("owning_team", "can_manage"),
        TupleToUserset("repo", "can_merge_protected"),
      ]),
    ]),
  )
  namespaces.set("service", { name: "service", relations: svc_rels })

  { namespaces, }
}

pub fn Schema::get_rewrite(
  self : Schema,
  ns : String,
  relation : String,
) -> UsersetRewrite? {
  match self.namespaces.get(ns) {
    None => None
    Some(cfg) => cfg.relations.get(relation)
  }
}
