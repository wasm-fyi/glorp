(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let inputs = Array.make 2048 0
let rev_start = Array.make 513 0
let reverse_next = Array.make 513 0
let reverse_edge = Array.make 2048 0
let visited = Array.make 512 0
let component_label = Array.make 512 0
let vertex_stack = Array.make 512 0
let edge_stack = Array.make 512 0
let finish_order = Array.make 512 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let repository = ref (0) in
    while (!repository < 24) do
      let vertex = ref (0) in
      while (!vertex <= 512) do
        rev_start.(!vertex) <- 0;
        vertex := (!vertex + 1);
      done;
      vertex := 0;
      while (!vertex < 512) do
        visited.(!vertex) <- 0;
        component_label.(!vertex) <- 0;
        let j = ref (0) in
        while (!j < 4) do
          let target = ref ((((!vertex / 32) * 32) + ((((!vertex * (!j + 3)) + (!j * 17)) + (!repository * 11)) mod 32))) in
          if ((!j = 3) && (!vertex < 480) && (((!vertex + !repository) mod 19) = 0)) then begin
            target := (!target + 32);
          end;
          inputs.(((!vertex * 4) + !j)) <- !target;
          rev_start.((!target + 1)) <- (rev_start.((!target + 1)) + 1);
          j := (!j + 1);
        done;
        vertex := (!vertex + 1);
      done;
      vertex := 0;
      while (!vertex < 512) do
        rev_start.((!vertex + 1)) <- (rev_start.((!vertex + 1)) + rev_start.(!vertex));
        reverse_next.(!vertex) <- rev_start.(!vertex);
        vertex := (!vertex + 1);
      done;
      let edge = ref (0) in
      while (!edge < 2048) do
        let target = ref (inputs.(!edge)) in
        let slot = ref (reverse_next.(!target)) in
        reverse_edge.(!slot) <- (!edge / 4);
        reverse_next.(!target) <- (!slot + 1);
        edge := (!edge + 1);
      done;
      let finished = ref (0) in
      let root = ref (0) in
      while (!root < 512) do
        if (visited.(!root) = 0) then begin
          visited.(!root) <- 1;
          vertex_stack.(0) <- !root;
          edge_stack.(0) <- 0;
          let depth = ref (1) in
          while (!depth > 0) do
            vertex := vertex_stack.((!depth - 1));
            let probe = ref (edge_stack.((!depth - 1))) in
            if (!probe = 4) then begin
              finish_order.(!finished) <- !vertex;
              finished := (!finished + 1);
              depth := (!depth - 1);
            end else begin
              edge_stack.((!depth - 1)) <- (!probe + 1);
              let target = ref (inputs.(((!vertex * 4) + !probe))) in
              if (visited.(!target) = 0) then begin
                visited.(!target) <- 1;
                vertex_stack.(!depth) <- !target;
                edge_stack.(!depth) <- 0;
                depth := (!depth + 1);
              end;
            end;
          done;
        end;
        root := (!root + 1);
      done;
      let group = ref (1) in
      while (!finished > 0) do
        finished := (!finished - 1);
        root := finish_order.(!finished);
        if (component_label.(!root) = 0) then begin
          component_label.(!root) <- !group;
          vertex_stack.(0) <- !root;
          let depth = ref (1) in
          let size = ref (0) in
          let smallest = ref (!root) in
          while (!depth > 0) do
            depth := (!depth - 1);
            vertex := vertex_stack.(!depth);
            size := (!size + 1);
            if (!vertex < !smallest) then begin
              smallest := !vertex;
            end;
            edge := rev_start.(!vertex);
            let limit = ref (rev_start.((!vertex + 1))) in
            while (!edge < !limit) do
              let target = ref (reverse_edge.(!edge)) in
              if (component_label.(!target) = 0) then begin
                component_label.(!target) <- !group;
                vertex_stack.(!depth) <- !target;
                depth := (!depth + 1);
              end;
              edge := (!edge + 1);
            done;
          done;
          component_label.(!smallest) <- (512 + (!size * 1024));
          group := (!group + 1);
        end;
      done;
      vertex := 0;
      while (!vertex < 512) do
        if (component_label.(!vertex) > 512) then begin
          let encoded = ref (component_label.(!vertex)) in
          digest := (mix (!digest) (!vertex));
          digest := (mix (!digest) ((!encoded / 1024)));
        end;
        vertex := (!vertex + 1);
      done;
      repository := (!repository + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
