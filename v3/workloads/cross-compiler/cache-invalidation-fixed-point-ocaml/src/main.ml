(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let dependency_left = Array.make 1360 0
let dependency_right = Array.make 1360 0
let invalidation = Array.make 1360 0
let visited_pass = Array.make 1360 0
let job_duration = Array.make 1360 0
let schedule = Array.make 1360 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let checkout_id = ref (0) in
    while (!checkout_id < 24) do
      let node_id = ref (0) in
      while (!node_id < 1360) do
        let stage = ref ((!node_id / 16)) in
        if (!stage = 0) then begin
          dependency_left.(!node_id) <- !node_id;
          dependency_right.(!node_id) <- !node_id;
        end else begin
          let parent_base = ref (((!stage - 1) * 16)) in
          let stripe = ref ((((!node_id * 31) + (!checkout_id * 17)) mod 16)) in
          dependency_left.(!node_id) <- (!parent_base + !stripe);
          dependency_right.(!node_id) <- (!parent_base + (((!stripe + 1) + (!stage mod 11)) mod 16));
        end;
        invalidation.(!node_id) <- 0;
        visited_pass.(!node_id) <- 0;
        schedule.(!node_id) <- 0;
        job_duration.(!node_id) <- (1 + ((((!node_id * 47) + (!checkout_id * 31)) + (!stage * 17)) mod 59));
        node_id := (!node_id + 1);
      done;
      let update = ref (0) in
      while (!update < 4) do
        let leaf = ref (((((!checkout_id * 31) + (!update * 47)) + (!update / 7)) mod 16)) in
        invalidation.(!leaf) <- (!update + 1);
        let lower = ref ((16 + (((!checkout_id * 71) + (!update * 13)) mod 640))) in
        invalidation.(!lower) <- (!update + 1);
        let wave = ref (0) in
        let changed = ref (1) in
        while (!changed > 0) do
          changed := 0;
          node_id := 1360;
          while (!node_id > 16) do
            node_id := (!node_id - 1);
            if (invalidation.(!node_id) < (!update + 1)) then begin
              let left = ref (dependency_left.(!node_id)) in
              let right = ref (dependency_right.(!node_id)) in
              if ((invalidation.(!left) = (!update + 1)) || (invalidation.(!right) = (!update + 1))) then begin
                invalidation.(!node_id) <- (!update + 1);
                visited_pass.(!node_id) <- (!wave + 1);
                changed := (!changed + 1);
              end;
            end;
          done;
          wave := (!wave + 1);
        done;
        node_id := 0;
        let duration = ref (0) in
        while (!node_id < 1360) do
          if (invalidation.(!node_id) = (!update + 1)) then begin
            let delay = ref (0) in
            if (!node_id >= 16) then begin
              let left = ref (dependency_left.(!node_id)) in
              let right = ref (dependency_right.(!node_id)) in
              if (invalidation.(!left) = (!update + 1)) then begin
                delay := schedule.(!left);
              end;
              if ((invalidation.(!right) = (!update + 1)) && (schedule.(!right) > !delay)) then begin
                delay := schedule.(!right);
              end;
            end;
            duration := (!delay + job_duration.(!node_id));
            schedule.(!node_id) <- !duration;
            digest := (mix (!digest) (((17 * !duration) + visited_pass.(!node_id))));
            visited_pass.(!node_id) <- 0;
          end;
          node_id := (!node_id + 1);
        done;
        digest := (mix (!digest) (!wave));
        update := (!update + 1);
      done;
      checkout_id := (!checkout_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
