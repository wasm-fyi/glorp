(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let timestamps = Array.make 3072 0
let codes = Array.make 3072 0
let amounts = Array.make 3072 0
let active = Array.make 96 0
let total_value = Array.make 96 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let scenario = ref (0) in
    while (!scenario < 35) do
      let key = ref (0) in
      while (!key < 96) do
        active.(!key) <- 0;
        total_value.(!key) <- 0;
        key := (!key + 1);
      done;
      let sensor_time = ref (0) in
      let item = ref (0) in
      while (!item < 3072) do
        sensor_time := (!sensor_time + ((((!item * 17) + (!scenario * 23)) + ((!item / 19) * 31)) mod 9));
        timestamps.(!item) <- !sensor_time;
        codes.(!item) <- ((((!item * 119) + (!scenario * 61)) + ((!item / 13) * 31)) mod 96);
        amounts.(!item) <- (2 + (((!item * 97) + (!scenario * 23)) mod 193));
        item := (!item + 1);
      done;
      let lower = ref (0) in
      let upper = ref (0) in
      let query_time = ref (0) in
      let query_id = ref (0) in
      while (!query_id < 2048) do
        query_time := (!query_time + ((((!query_id * 29) + (!scenario * 47)) + ((!query_id / 17) * 13)) mod 13));
        let until = ref ((!query_time + 15)) in
        let after = ref ((!query_time - 35)) in
        let adding = ref (1) in
        while ((!upper < 3072) && (!adding > 0)) do
          if (timestamps.(!upper) <= !until) then begin
            key := codes.(!upper);
            active.(!key) <- (active.(!key) + 1);
            total_value.(!key) <- (total_value.(!key) + amounts.(!upper));
            upper := (!upper + 1);
          end else begin
            adding := 0;
          end;
        done;
        let removing = ref (1) in
        while ((!lower < !upper) && (!removing > 0)) do
          if (timestamps.(!lower) < !after) then begin
            key := codes.(!lower);
            active.(!key) <- (active.(!key) - 1);
            total_value.(!key) <- (total_value.(!key) - amounts.(!lower));
            lower := (!lower + 1);
          end else begin
            removing := 0;
          end;
        done;
        key := ((((!query_id * 71) + ((!query_id / 9) * 41)) + (!scenario * 131)) mod 96);
        digest := (mix (!digest) (active.(!key)));
        digest := (mix (!digest) (total_value.(!key)));
        query_id := (!query_id + 1);
      done;
      scenario := (!scenario + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
