(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let energy = Array.make 192 0
let price = Array.make 193 0
let cheaper = Array.make 193 0
let station_stack = Array.make 193 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let route = ref (0) in
    while (!route < 32) do
      let i = ref (0) in
      let capacity = ref ((30 + (!route mod 11))) in
      while (!i < 192) do
        energy.(!i) <- (2 + ((((!i * 17) + (!route * 11)) + ((!i / 9) * 23)) mod 13));
        price.(!i) <- (3 + ((((!i * 31) + (!route * 23)) + ((!i / 11) * 17)) mod 113));
        i := (!i + 1);
      done;
      price.(192) <- 0;
      station_stack.(0) <- 192;
      let used = ref (1) in
      i := 192;
      while (!i > 0) do
        i := (!i - 1);
        let dropping = ref (1) in
        while ((!used > 0) && (!dropping > 0)) do
          let ahead = ref (station_stack.((!used - 1))) in
          if (price.(!ahead) >= price.(!i)) then begin
            used := (!used - 1);
          end else begin
            dropping := 0;
          end;
        done;
        cheaper.(!i) <- station_stack.((!used - 1));
        station_stack.(!used) <- !i;
        used := (!used + 1);
      done;
      let stored = ref (0) in
      let expense = ref (0) in
      i := 0;
      while (!i < 192) do
        let desired = ref (0) in
        let j = ref (!i) in
        while ((!j < cheaper.(!i)) && (!desired < !capacity)) do
          desired := (!desired + energy.(!j));
          j := (!j + 1);
        done;
        if (!desired > !capacity) then begin
          desired := !capacity;
        end;
        if (!desired > !stored) then begin
          expense := (!expense + ((!desired - !stored) * price.(!i)));
          stored := !desired;
        end;
        stored := (!stored - energy.(!i));
        i := (!i + 1);
      done;
      digest := (mix (!digest) (!expense));
      route := (!route + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
