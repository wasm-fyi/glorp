(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let feature_id = Array.make 744 0
let thresholds = Array.make 744 0
let missing_direction = Array.make 744 0
let leaf_class = Array.make 768 0
let sensors = Array.make 16 0
let scores = Array.make 8 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let scenario = ref (0) in
    while (!scenario < 22) do
      let tree = ref (0) in
      while (!tree < 24) do
        let node_id = ref (0) in
        while (!node_id < 31) do
          let index = ref (((!tree * 31) + !node_id)) in
          feature_id.(!index) <- ((((!tree * 19) + (!node_id * 31)) + (!scenario * 13)) mod 16);
          thresholds.(!index) <- (80 + ((((!index * 97) + (!scenario * 83)) + ((!index / 17) * 31)) mod 364));
          missing_direction.(!index) <- ((((!tree * 71) + (!node_id * 59)) + (!scenario * 43)) mod 2);
          node_id := (!node_id + 1);
        done;
        let leaf = ref (0) in
        while (!leaf < 32) do
          let index = ref (((!tree * 32) + !leaf)) in
          leaf_class.(!index) <- ((((!index * 13) + ((!index / 19) * 17)) + (!scenario * 19)) mod 8);
          leaf := (!leaf + 1);
        done;
        tree := (!tree + 1);
      done;
      let observation = ref (0) in
      while (!observation < 1024) do
        let field = ref (0) in
        while (!field < 16) do
          sensors.(!field) <- ((((!observation * (13 + (!field * 17))) + (!scenario * 31)) + ((!observation / 23) * 19)) mod 512);
          if (((((!observation * 31) + (!field * 37)) + (!scenario * 23)) mod 43) < 8) then begin
            sensors.(!field) <- (-(1));
          end;
          field := (!field + 1);
        done;
        let class_id = ref (0) in
        while (!class_id < 8) do
          scores.(!class_id) <- 0;
          class_id := (!class_id + 1);
        done;
        tree := 0;
        while (!tree < 24) do
          let node_id = ref (0) in
          while (!node_id < 31) do
            let index = ref (((!tree * 31) + !node_id)) in
            field := feature_id.(!index);
            let value = ref (sensors.(!field)) in
            let direction = ref (missing_direction.(!index)) in
            if (!value >= 0) then begin
              direction := 0;
              if (!value > thresholds.(!index)) then begin
                direction := 1;
              end;
            end;
            node_id := (((2 * !node_id) + !direction) + 1);
          done;
          class_id := leaf_class.((((!tree * 32) + !node_id) - 31));
          scores.(!class_id) <- ((scores.(!class_id) + 1) + (!tree mod 4));
          tree := (!tree + 1);
        done;
        let predicted = ref (0) in
        class_id := 1;
        while (!class_id < 8) do
          if (scores.(!class_id) > scores.(!predicted)) then begin
            predicted := !class_id;
          end;
          class_id := (!class_id + 1);
        done;
        digest := (mix (!digest) (((!predicted * 128) + scores.(!predicted))));
        observation := (!observation + 1);
      done;
      scenario := (!scenario + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
