(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let residual = Array.make 2304 0
let queue = Array.make 48 0
let parent_node = Array.make 48 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let network = ref (0) in
    while (!network < 25) do
      let i = ref (0) in
      while (!i < 2304) do
        residual.(!i) <- 0;
        i := (!i + 1);
      done;
      let node_id = ref (1) in
      while (!node_id < 47) do
        if (!node_id < 13) then begin
          residual.(!node_id) <- (6 + (((!node_id * 19) + (!network * 23)) mod 37));
        end;
        if (!node_id > 34) then begin
          residual.(((!node_id * 48) + 47)) <- (9 + (((!node_id * 43) + (!network * 11)) mod 29));
        end;
        let target = ref ((!node_id + 1)) in
        while (!target < 47) do
          if ((((((!node_id * 31) + (!target * 19)) + (!network * 11)) mod 83) < 11) || (!target = (!node_id + 1))) then begin
            residual.(((!node_id * 48) + !target)) <- (1 + ((((!node_id * 13) + (!target * 29)) + (!network * 37)) mod 24));
          end;
          target := (!target + 1);
        done;
        node_id := (!node_id + 1);
      done;
      let total = ref (0) in
      let searching = ref (1) in
      while (!searching > 0) do
        i := 0;
        while (!i < 48) do
          parent_node.(!i) <- (-(1));
          i := (!i + 1);
        done;
        parent_node.(0) <- 0;
        queue.(0) <- 0;
        let read_index = ref (0) in
        let write_index = ref (1) in
        while ((!read_index < !write_index) && (parent_node.(47) < 0)) do
          node_id := queue.(!read_index);
          let target = ref (0) in
          while (!target < 48) do
            if ((parent_node.(!target) < 0) && (residual.(((!node_id * 48) + !target)) > 0)) then begin
              parent_node.(!target) <- !node_id;
              queue.(!write_index) <- !target;
              write_index := (!write_index + 1);
            end;
            target := (!target + 1);
          done;
          read_index := (!read_index + 1);
        done;
        if (parent_node.(47) < 0) then begin
          searching := 0;
        end else begin
          let water = ref (1000) in
          node_id := 47;
          while (!node_id > 0) do
            let from_id = ref (parent_node.(!node_id)) in
            let capacity = ref (residual.(((!from_id * 48) + !node_id))) in
            if (!capacity < !water) then begin
              water := !capacity;
            end;
            node_id := !from_id;
          done;
          node_id := 47;
          while (!node_id > 0) do
            let from_id = ref (parent_node.(!node_id)) in
            let forward_index = ref (((!from_id * 48) + !node_id)) in
            let reverse_index = ref (((!node_id * 48) + !from_id)) in
            residual.(!forward_index) <- (residual.(!forward_index) - !water);
            residual.(!reverse_index) <- (residual.(!reverse_index) + !water);
            node_id := !from_id;
          done;
          total := (!total + !water);
        end;
      done;
      digest := (mix (!digest) (!total));
      network := (!network + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
