fn make_material_spec(name : String, r : Double, g : Double, b : Double, rough : Double, metal : Double) -> PrimSpec {
  {
    ..PrimSpec::new(name, Def, "Material"),
    attrs: [
      ("inputs:diffuseColor", VVec3(Vec3::new(r, g, b))),
      ("inputs:roughness", VFloat(rough)),
      ("inputs:metallic", VFloat(metal)),
      ("inputs:ior", VFloat(1.48)),
    ],
  }
}

fn make_box_mesh(name : String, half : Vec3, subdivisions : Int, time_amp : Double) -> PrimSpec {
  {
    ..PrimSpec::new(name, Def, "Mesh"),
    attrs: [
      ("extent_half", VVec3(half)),
      ("subdiv_level", VInt(subdivisions)),
      ("xformOp:translate", VTimeSamples([
        (0.0, Vec3::new(0.0, 0.0, 0.0)),
        (12.0, Vec3::new(time_amp, time_amp * 0.4, -time_amp * 0.25)),
        (24.0, Vec3::new(-time_amp * 0.5, time_amp * 0.8, time_amp * 0.3)),
      ])),
      ("xformOp:scale", VVec3(Vec3::new(1.0, 1.0, 1.0))),
    ],
  }
}

fn build_asset_robot_layer() -> SdfLayer {
  // Class prim inherited by all robot joints
  let base_joint_class : PrimSpec = {
    ..PrimSpec::new("_BaseJoint", Class, "Xform"),
    attrs: [
      ("xformOp:scale", VVec3(Vec3::new(1.0, 1.0, 1.0))),
      ("physics:mass", VFloat(4.25)),
    ],
    mat_binding: Some(("/Looks/AlloyBrushed", WeakerThanDescendants)),
  }

  let chassis_lo = make_box_mesh("ChassisGeom", Vec3::new(0.6, 0.35, 0.8), 1, 0.05)
  let chassis_hi = make_box_mesh("ChassisGeom", Vec3::new(0.62, 0.36, 0.82), 3, 0.05)

  let arm_pristine : PrimSpec = {
    ..PrimSpec::new("Arm", Def, "Xform"),
    inherits: ["/_BaseJoint"],
    attrs: [
      ("xformOp:translate", VVec3(Vec3::new(0.75, 0.9, 0.0))),
      ("xformOp:rotateY", VFloat(25.0)),
    ],
    children: [
      make_box_mesh("UpperLink", Vec3::new(0.18, 0.45, 0.18), 2, 0.18),
      {
        ..PrimSpec::new("Wrist", Def, "Xform"),
        attrs: [("xformOp:translate", VVec3(Vec3::new(0.0, 0.85, 0.1)))],
        children: [make_box_mesh("Gripper", Vec3::new(0.12, 0.14, 0.22), 2, 0.08)],
      },
    ],
  }

  let arm_weathered : PrimSpec = {
    ..PrimSpec::new("Arm", Over, "Xform"),
    mat_binding: Some(("/Looks/WeatheredSteel", StrongerThanDescendants)),
    children: [
      {
        ..PrimSpec::new("Wrist", Over, "Xform"),
        attrs: [("xformOp:rotateY", VFloat(-18.0))],
        children: [],
      },
    ],
  }

  let robot_root : PrimSpec = {
    ..PrimSpec::new("Robot", Def, "Xform"),
    inherits: ["/_BaseJoint"],
    variant_selections: [("lod", "high"), ("finish", "pristine")],
    variant_sets: [
      {
        set_name: "lod",
        branches: [
          {
            name: "low",
            spec: {
              ..PrimSpec::new("Robot", Over, "Xform"),
              children: [chassis_lo],
            },
          },
          {
            name: "high",
            spec: {
              ..PrimSpec::new("Robot", Over, "Xform"),
              children: [chassis_hi],
            },
          },
        ],
      },
      {
        set_name: "finish",
        branches: [
          {
            name: "pristine",
            spec: {
              ..PrimSpec::new("Robot", Over, "Xform"),
              mat_binding: Some(("/Looks/ChromeClean", WeakerThanDescendants)),
              children: [arm_pristine],
            },
          },
          {
            name: "weathered",
            spec: {
              ..PrimSpec::new("Robot", Over, "Xform"),
              mat_binding: Some(("/Looks/WeatheredSteel", StrongerThanDescendants)),
              children: [arm_pristine, arm_weathered],
            },
          },
        ],
      },
    ],
    children: [
      {
        ..PrimSpec::new("BaseWheel", Def, "Xform"),
        inherits: ["/_BaseJoint"],
        attrs: [("xformOp:translate", VVec3(Vec3::new(-0.4, 0.2, 0.5)))],
        children: [make_box_mesh("Tire", Vec3::new(0.22, 0.22, 0.12), 2, 0.02)],
      },
    ],
  }

  { id: "asset_robot.usda", sublayers: [], root_prims: [base_joint_class, robot_root] }
}

fn build_asset_gantry_layer() -> SdfLayer {
  let gantry_frame : PrimSpec = {
    ..PrimSpec::new("Gantry", Def, "Xform"),
    attrs: [("xformOp:translate", VVec3(Vec3::new(0.0, 2.8, 0.0)))],
    mat_binding: Some(("/Looks/HazardYellow", WeakerThanDescendants)),
    variant_selections: [("span", "wide")],
    variant_sets: [
      {
        set_name: "span",
        branches: [
          {
            name: "narrow",
            spec: {
              ..PrimSpec::new("Gantry", Over, "Xform"),
              children: [make_box_mesh("CrossBeam", Vec3::new(2.2, 0.25, 0.3), 1, 0.0)],
            },
          },
          {
            name: "wide",
            spec: {
              ..PrimSpec::new("Gantry", Over, "Xform"),
              children: [
                make_box_mesh("CrossBeam", Vec3::new(4.4, 0.28, 0.32), 2, 0.04),
                {
                  ..PrimSpec::new("Hoist", Def, "Xform"),
                  references: [{ target_layer: "asset_robot.usda", target_path: "/Robot", is_payload: true }],
                  variant_selections: [("lod", "low"), ("finish", "weathered")],
                  attrs: [
                    ("xformOp:translate", VVec3(Vec3::new(1.5, -1.8, 0.0))),
                    ("xformOp:scale", VVec3(Vec3::new(0.65, 0.65, 0.65))),
                  ],
                  children: [],
                },
              ],
            },
          },
        ],
      },
    ],
    children: [
      make_box_mesh("LeftPillar", Vec3::new(0.25, 1.5, 0.25), 1, 0.0),
      make_box_mesh("RightPillar", Vec3::new(0.25, 1.5, 0.25), 1, 0.0),
    ],
  }

  { id: "asset_gantry.usda", sublayers: [], root_prims: [gantry_frame] }
}

fn build_lookdev_layer() -> SdfLayer {
  let looks : PrimSpec = {
    ..PrimSpec::new("Looks", Def, "Scope"),
    children: [
      make_material_spec("AlloyBrushed", 0.72, 0.74, 0.78, 0.35, 0.85),
      make_material_spec("ChromeClean", 0.94, 0.95, 0.97, 0.08, 0.98),
      make_material_spec("WeatheredSteel", 0.44, 0.36, 0.31, 0.72, 0.65),
      make_material_spec("HazardYellow", 0.92, 0.72, 0.12, 0.42, 0.15),
      make_material_spec("FloorConcrete", 0.38, 0.40, 0.42, 0.88, 0.0),
      make_material_spec("EmissiveBeacon", 0.20, 0.88, 0.98, 0.15, 0.0),
    ],
  }
  { id: "lookdev_mat.usda", sublayers: [], root_prims: [looks] }
}

fn build_shot_over_layer() -> SdfLayer {
  // Stronger shot-level overrides on referenced robots & variant switches
  let world_over : PrimSpec = {
    ..PrimSpec::new("World", Over, "Xform"),
    children: [
      {
        ..PrimSpec::new("BayA", Over, "Xform"),
        children: [
          {
            ..PrimSpec::new("HeroBot", Over, "Xform"),
            variant_selections: [("finish", "weathered")],
            attrs: [("xformOp:rotateY", VFloat(42.0))],
            children: [
              {
                ..PrimSpec::new("Arm", Over, "Xform"),
                mat_binding: Some(("/Looks/EmissiveBeacon", StrongerThanDescendants)),
                children: [],
              },
            ],
          },
        ],
      },
    ],
  }
  { id: "shot_over.usda", sublayers: [], root_prims: [world_over] }
}

fn build_root_layer() -> SdfLayer {
  let bay_children : Array[PrimSpec] = []
  bay_children.push({
    ..PrimSpec::new("HeroBot", Def, "Xform"),
    references: [{ target_layer: "asset_robot.usda", target_path: "/Robot", is_payload: false }],
    attrs: [("xformOp:translate", VVec3(Vec3::new(0.0, 0.0, 0.0)))],
    children: [],
  })

  // Array of 6 assembly stations referencing robots + gantries with different variants & relocations
  for i = 0; i < 6; i = i + 1 {
    let px = (i % 3).to_double() * 4.5 - 4.5
    let pz = (i / 3).to_double() * 5.0 - 2.5
    let lod_sel = if i % 2 == 0 { "high" } else { "low" }
    let fin_sel = if i % 3 == 0 { "weathered" } else { "pristine" }
    let station : PrimSpec = {
      ..PrimSpec::new("Station_" + i.to_string(), Def, "Xform"),
      attrs: [
        ("xformOp:translate", VVec3(Vec3::new(px, 0.0, pz))),
        ("xformOp:rotateY", VFloat((i * 15).to_double())),
      ],
      children: [
        {
          ..PrimSpec::new("Bot", Def, "Xform"),
          references: [{ target_layer: "asset_robot.usda", target_path: "/Robot", is_payload: true }],
          variant_selections: [("lod", lod_sel), ("finish", fin_sel)],
          children: [],
        },
        {
          ..PrimSpec::new("Rig", Def, "Xform"),
          references: [{ target_layer: "asset_gantry.usda", target_path: "/Gantry", is_payload: false }],
          variant_selections: [("span", if i % 2 == 0 { "wide" } else { "narrow" })],
          children: [],
        },
      ],
    }
    bay_children.push(station)
  }

  let world : PrimSpec = {
    ..PrimSpec::new("World", Def, "Xform"),
    mat_binding: Some(("/Looks/FloorConcrete", WeakerThanDescendants)),
    children: [
      make_box_mesh("FloorSlab", Vec3::new(18.0, 0.25, 14.0), 2, 0.0),
      {
        ..PrimSpec::new("BayA", Def, "Xform"),
        children: bay_children,
      },
      {
        ..PrimSpec::new("DeactivatedStandin", Def, "Xform"),
        active: Some(false),
        references: [{ target_layer: "asset_robot.usda", target_path: "/Robot", is_payload: false }],
        children: [],
      },
    ],
  }

  {
    id: "root_shot.usda",
    sublayers: ["shot_over.usda", "lookdev_mat.usda"],
    root_prims: [world],
  }
}

pub fn build_stage_layers() -> @hashmap.HashMap[String, SdfLayer] {
  let map = @hashmap.new()
  let l0 = build_root_layer()
  let l1 = build_shot_over_layer()
  let l2 = build_lookdev_layer()
  let l3 = build_asset_robot_layer()
  let l4 = build_asset_gantry_layer()
  map.set(l0.id, l0)
  map.set(l1.id, l1)
  map.set(l2.id, l2)
  map.set(l3.id, l3)
  map.set(l4.id, l4)
  map
}
