(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let optimal = Array.make 512 0
let next_cost = Array.make 512 0
let merged_map = Array.make 512 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let project = ref (0) in
    while (!project < 48) do
      let subset = ref (0) in
      while (!subset < 512) do
        optimal.(!subset) <- 20000;
        subset := (!subset + 1);
      done;
      optimal.(0) <- 0;
      let worker = ref (0) in
      while (!worker < 57) do
        let skills = ref (((((!worker * 53) + (!project * 31)) + ((!worker / 11) * 173)) mod 512)) in
        let charge = ref ((31 + ((((!worker * 71) + (!project * 13)) + ((!worker / 5) * 19)) mod 877))) in
        subset := 0;
        while (!subset < 512) do
          next_cost.(!subset) <- optimal.(!subset);
          subset := (!subset + 1);
        done;
        merged_map.(0) <- !skills;
        let stride = ref (1) in
        while (!stride < 512) do
          let added = ref (0) in
          if (((!skills / !stride) mod 2) = 0) then begin
            added := !stride;
          end;
          subset := 0;
          while (!subset < !stride) do
            merged_map.((!subset + !stride)) <- (merged_map.(!subset) + !added);
            subset := (!subset + 1);
          done;
          stride := (!stride * 2);
        done;
        subset := 0;
        while (!subset < 512) do
          let merged = ref (merged_map.(!subset)) in
          let quote = ref ((optimal.(!subset) + !charge)) in
          if (!quote < next_cost.(!merged)) then begin
            next_cost.(!merged) <- !quote;
          end;
          subset := (!subset + 1);
        done;
        subset := 0;
        while (!subset < 512) do
          optimal.(!subset) <- next_cost.(!subset);
          subset := (!subset + 1);
        done;
        worker := (!worker + 1);
      done;
      let bit = ref (1) in
      while (!bit < 512) do
        subset := 0;
        while (!subset < 512) do
          if (((!subset / !bit) mod 2) = 0) then begin
            let bigger = ref ((!subset + !bit)) in
            if (optimal.(!bigger) < optimal.(!subset)) then begin
              optimal.(!subset) <- optimal.(!bigger);
            end;
          end;
          subset := (!subset + 1);
        done;
        bit := (!bit * 2);
      done;
      subset := 0;
      while (!subset < 512) do
        digest := (mix (!digest) (optimal.(!subset)));
        subset := (!subset + 1);
      done;
      project := (!project + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
