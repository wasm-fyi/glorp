(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let required = Array.make 512 0
let stock = Array.make 512 0
let ordered = Array.make 512 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let forecast = ref (0) in
    while (!forecast < 40) do
      let item = ref (0) in
      while (!item < 512) do
        required.(!item) <- 0;
        if (!item > 463) then begin
          required.(!item) <- (20 + (((!item * 71) + (!forecast * 31)) mod 127));
        end;
        stock.(!item) <- ((((!item * 31) + ((!item / 19) * 17)) + (!forecast * 43)) mod 93);
        ordered.(!item) <- 0;
        item := (!item + 1);
      done;
      item := 512;
      while (!item > 0) do
        item := (!item - 1);
        let missing = ref ((required.(!item) - stock.(!item))) in
        if (!missing > 0) then begin
          let lot = ref ((3 + (((!item * 13) + (!forecast * 11)) mod 41))) in
          let amount = ref (((((!missing + !lot) - 1) / !lot) * !lot)) in
          ordered.(!item) <- (!amount mod 1000003);
          if (!item > 0) then begin
            let requirement = ref (0) in
            let count = ref ((1 + (((!item * 97) + (!forecast * 31)) mod 5))) in
            while (!requirement < !count) do
              let component_id = ref (((((!item * (17 + (!requirement * 31))) + (!forecast * 19)) + ((!item / 11) * 7)) mod !item)) in
              let units = ref ((1 + ((((!item * 31) + (!requirement * 7)) + !forecast) mod 5))) in
              let projected = ref ((required.(!component_id) + (!amount * !units))) in
              if (!projected > 8000000) then begin
                projected := 8000000;
              end;
              required.(!component_id) <- !projected;
              requirement := (!requirement + 1);
            done;
          end;
        end;
      done;
      item := 0;
      while (!item < 512) do
        digest := (mix (!digest) (ordered.(!item)));
        item := (!item + 1);
      done;
      forecast := (!forecast + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
