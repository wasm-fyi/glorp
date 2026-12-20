(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let head_edge = Array.make 384 0
let edge_next = Array.make 3072 0
let target_node = Array.make 3072 0
let degrees = Array.make 384 0
let order_id = Array.make 384 0
let queue = Array.make 384 0
let candidates = Array.make 384 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let mesh_case = ref (0) in
    while (!mesh_case < 24) do
      let vertex = ref (0) in
      while (!vertex < 384) do
        head_edge.(!vertex) <- 0;
        degrees.(!vertex) <- 0;
        order_id.(!vertex) <- (-(1));
        vertex := (!vertex + 1);
      done;
      let edge = ref (0) in
      vertex := 0;
      while (!vertex < 384) do
        let side_no = ref (0) in
        while (!side_no < 3) do
          let destination = ref ((((!vertex + 1) + ((((!vertex * (!side_no + 7)) + (!mesh_case * 13)) + (!side_no * 17)) mod 79)) mod 384)) in
          if (!side_no = 0) then begin
            destination := ((!vertex + 1) mod 384);
          end;
          target_node.(!edge) <- !destination;
          edge_next.(!edge) <- head_edge.(!vertex);
          head_edge.(!vertex) <- (!edge + 1);
          target_node.((!edge + 1)) <- !vertex;
          edge_next.((!edge + 1)) <- head_edge.(!destination);
          head_edge.(!destination) <- (!edge + 2);
          degrees.(!vertex) <- (degrees.(!vertex) + 1);
          degrees.(!destination) <- (degrees.(!destination) + 1);
          edge := (!edge + 2);
          side_no := (!side_no + 1);
        done;
        vertex := (!vertex + 1);
      done;
      let root = ref (0) in
      vertex := 1;
      while (!vertex < 384) do
        if (degrees.(!vertex) < degrees.(!root)) then begin
          root := !vertex;
        end;
        vertex := (!vertex + 1);
      done;
      let read_index = ref (0) in
      let write_index = ref (1) in
      order_id.(!root) <- 0;
      queue.(0) <- !root;
      while (!read_index < !write_index) do
        vertex := queue.(!read_index);
        edge := head_edge.(!vertex);
        let candidate_count = ref (0) in
        while (!edge > 0) do
          let neighbor = ref (target_node.((!edge - 1))) in
          if (order_id.(!neighbor) < 0) then begin
            order_id.(!neighbor) <- 0;
            let position = ref (!candidate_count) in
            let key = ref (((degrees.(!neighbor) * 384) + !neighbor)) in
            let sorting = ref (1) in
            while ((!position > 0) && (!sorting > 0)) do
              let previous_id = ref (candidates.((!position - 1))) in
              if (((degrees.(!previous_id) * 384) + !previous_id) > !key) then begin
                candidates.(!position) <- !previous_id;
                position := (!position - 1);
              end else begin
                sorting := 0;
              end;
            done;
            candidates.(!position) <- !neighbor;
            candidate_count := (!candidate_count + 1);
          end;
          edge := edge_next.((!edge - 1));
        done;
        let i = ref (0) in
        while (!i < !candidate_count) do
          let neighbor = ref (candidates.(!i)) in
          order_id.(!neighbor) <- !write_index;
          queue.(!write_index) <- !neighbor;
          write_index := (!write_index + 1);
          i := (!i + 1);
        done;
        read_index := (!read_index + 1);
      done;
      let prior_width = ref (0) in
      let reordered_width = ref (0) in
      let distance_sum = ref (0) in
      vertex := 0;
      while (!vertex < 384) do
        edge := head_edge.(!vertex);
        while (!edge > 0) do
          let neighbor = ref (target_node.((!edge - 1))) in
          let old_delta = ref ((!vertex - !neighbor)) in
          let new_delta = ref ((order_id.(!vertex) - order_id.(!neighbor))) in
          if (!old_delta < 0) then begin
            old_delta := (0 - !old_delta);
          end;
          if (!new_delta < 0) then begin
            new_delta := (0 - !new_delta);
          end;
          if (!old_delta > !prior_width) then begin
            prior_width := !old_delta;
          end;
          if (!new_delta > !reordered_width) then begin
            reordered_width := !new_delta;
          end;
          distance_sum := (!distance_sum + !new_delta);
          edge := edge_next.((!edge - 1));
        done;
        vertex := (!vertex + 1);
      done;
      digest := (mix (!digest) (!prior_width));
      digest := (mix (!digest) (!reordered_width));
      digest := (mix (!digest) (!distance_sum));
      mesh_case := (!mesh_case + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
