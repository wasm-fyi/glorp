// Apollo Federation-style subgraph @key / @requires query planner

pub struct EntitySpec {
  type_name : String
  owner_subgraph : String
  key_field : String
  // field_name -> (subgraph, requires_fields)
  ext_fields : @hashmap.HashMap[String, (String, Array[String])]
  // nested relation fields owned by owner_subgraph -> target type
  child_types : @hashmap.HashMap[String, String]
}

pub struct SupergraphSchema {
  root_fields : @hashmap.HashMap[String, (String, String)] // root_field -> (subgraph, return_type)
  entities : @hashmap.HashMap[String, EntitySpec]
}

pub struct FetchStep {
  step_id : Int
  subgraph : String
  kind : String // "root" | "entities"
  entity_type : String
  key_field : String
  injected_keys : Array[String]
  projected_fields : Array[String]
  depends_on : Int // -1 if root
}

pub fn build_edge_supergraph() -> SupergraphSchema {
  let root_fields : @hashmap.HashMap[String, (String, String)] = @hashmap.HashMap([])
  root_fields["user"] = ("users", "User")
  root_fields["viewer"] = ("users", "User")
  root_fields["product"] = ("inventory", "Product")
  root_fields["topProducts"] = ("inventory", "Product")
  root_fields["order"] = ("orders", "Order")

  let entities : @hashmap.HashMap[String, EntitySpec] = @hashmap.HashMap([])

  let user_ext : @hashmap.HashMap[String, (String, Array[String])] = @hashmap.HashMap([])
  user_ext["recentOrders"] = ("orders", ["id"])
  user_ext["loyaltyTier"] = ("orders", ["id", "email"])
  user_ext["reviewCount"] = ("reviews", ["id"])
  let user_child : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  entities["User"] = {
    type_name: "User",
    owner_subgraph: "users",
    key_field: "id",
    ext_fields: user_ext,
    child_types: user_child,
  }

  let prod_ext : @hashmap.HashMap[String, (String, Array[String])] = @hashmap.HashMap([])
  prod_ext["reviews"] = ("reviews", ["sku"])
  prod_ext["ratingSummary"] = ("reviews", ["sku"])
  prod_ext["shippingEstimate"] = ("orders", ["sku", "weightGrams"])
  let prod_child : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  entities["Product"] = {
    type_name: "Product",
    owner_subgraph: "inventory",
    key_field: "sku",
    ext_fields: prod_ext,
    child_types: prod_child,
  }

  let order_ext : @hashmap.HashMap[String, (String, Array[String])] = @hashmap.HashMap([])
  order_ext["buyer"] = ("users", ["buyerId"])
  order_ext["fulfillmentStatus"] = ("inventory", ["id"])
  let order_child : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  order_child["items"] = "OrderItem"
  entities["Order"] = {
    type_name: "Order",
    owner_subgraph: "orders",
    key_field: "id",
    ext_fields: order_ext,
    child_types: order_child,
  }

  let item_ext : @hashmap.HashMap[String, (String, Array[String])] = @hashmap.HashMap([])
  item_ext["product"] = ("inventory", ["sku"])
  let item_child : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  entities["OrderItem"] = {
    type_name: "OrderItem",
    owner_subgraph: "orders",
    key_field: "sku",
    ext_fields: item_ext,
    child_types: item_child,
  }

  { root_fields, entities }
}

fn plan_entity_sels(
  schema : SupergraphSchema,
  type_name : String,
  current_subgraph : String,
  parent_step : Int,
  sels : Array[Selection],
  steps : Array[FetchStep],
  local_fields : Array[String],
  injected : Array[String],
) -> Unit {
  let spec_opt = schema.entities.get(type_name)
  let ext_grouped : @hashmap.HashMap[String, Array[(String, Array[String])]] = @hashmap.HashMap([])
  let ext_order : Array[String] = []

  for i = 0; i < sels.length(); i = i + 1 {
    match sels[i] {
      Field(f) =>
        match spec_opt {
          Some(spec) =>
            match spec.ext_fields.get(f.name) {
              Some((target_sg, reqs)) if target_sg != current_subgraph => {
                for r = 0; r < reqs.length(); r = r + 1 {
                  if !injected.contains(reqs[r]) {
                    injected.push(reqs[r])
                  }
                }
                match ext_grouped.get(target_sg) {
                  Some(arr) => arr.push((f.name, reqs))
                  None => {
                    ext_grouped[target_sg] = [(f.name, reqs)]
                    ext_order.push(target_sg)
                  }
                }
              }
              _ => {
                local_fields.push(f.name)
                if f.selections.length() > 0 {
                  match spec.child_types.get(f.name) {
                    Some(child_ty) => {
                      let sub_local : Array[String] = []
                      let sub_inj : Array[String] = []
                      plan_entity_sels(
                        schema,
                        child_ty,
                        current_subgraph,
                        parent_step,
                        f.selections,
                        steps,
                        sub_local,
                        sub_inj,
                      )
                    }
                    None => ()
                  }
                }
              }
            }
          None => local_fields.push(f.name)
        }
      InlineFragment(inf) =>
        plan_entity_sels(
          schema,
          inf.type_cond.unwrap_or(type_name),
          current_subgraph,
          parent_step,
          inf.selections,
          steps,
          local_fields,
          injected,
        )
      FragmentSpread(_) => ()
    }
  }

  match spec_opt {
    Some(spec) =>
      for i = 0; i < ext_order.length(); i = i + 1 {
        let sg = ext_order[i]
        let items = ext_grouped.get(sg).unwrap()
        let proj : Array[String] = []
        let keys : Array[String] = ["__typename"]
        for j = 0; j < items.length(); j = j + 1 {
          let (fname, reqs) = items[j]
          proj.push(fname)
          for r = 0; r < reqs.length(); r = r + 1 {
            if !keys.contains(reqs[r]) {
              keys.push(reqs[r])
            }
          }
        }
        let sid = steps.length()
        steps.push({
          step_id: sid,
          subgraph: sg,
          kind: "entities",
          entity_type: type_name,
          key_field: spec.key_field,
          injected_keys: keys,
          projected_fields: proj,
          depends_on: parent_step,
        })
      }
    None => ()
  }
}

pub fn plan_federated_query(schema : SupergraphSchema, op : OperationDef) -> Array[FetchStep] {
  let steps : Array[FetchStep] = []
  for i = 0; i < op.selections.length(); i = i + 1 {
    match op.selections[i] {
      Field(root_f) =>
        match schema.root_fields.get(root_f.name) {
          Some((root_sg, ret_type)) => {
            let sid = steps.length()
            let local_fields : Array[String] = []
            let injected : Array[String] = []
            steps.push({
              step_id: sid,
              subgraph: root_sg,
              kind: "root",
              entity_type: ret_type,
              key_field: root_f.name,
              injected_keys: [],
              projected_fields: [],
              depends_on: -1,
            })
            plan_entity_sels(
              schema,
              ret_type,
              root_sg,
              sid,
              root_f.selections,
              steps,
              local_fields,
              injected,
            )
            // Update root step with resolved local_fields + injected @key/@requires fields
            let updated : FetchStep = {
              step_id: sid,
              subgraph: root_sg,
              kind: "root",
              entity_type: ret_type,
              key_field: root_f.name,
              injected_keys: injected,
              projected_fields: local_fields,
              depends_on: -1,
            }
            steps[sid] = updated
          }
          None => ()
        }
      _ => ()
    }
  }
  steps
}

pub fn hash_fetch_plan(h : UInt64, steps : Array[FetchStep]) -> UInt64 {
  let mut acc = mix64(h, steps.length().to_uint64())
  for i = 0; i < steps.length(); i = i + 1 {
    let st = steps[i]
    acc = mix64(acc, st.step_id.to_uint64())
    acc = hash_str(acc, st.subgraph)
    acc = hash_str(acc, st.kind)
    acc = hash_str(acc, st.entity_type)
    acc = hash_str(acc, st.key_field)
    acc = mix64(acc, st.depends_on.to_uint64())
    for k = 0; k < st.injected_keys.length(); k = k + 1 {
      acc = hash_str(acc, st.injected_keys[k])
    }
    for p = 0; p < st.projected_fields.length(); p = p + 1 {
      acc = hash_str(acc, st.projected_fields[p])
    }
  }
  acc
}
