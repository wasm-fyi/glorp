(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let temperatures = Array.make 2304 0
let next_temperature = Array.make 2304 0
let conductivity = Array.make 2304 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let experiment = ref (0) in
    while (!experiment < 18) do
      let cell = ref (0) in
      while (!cell < 2304) do
        let x = ref ((!cell mod 48)) in
        let y = ref ((!cell / 48)) in
        temperatures.(!cell) <- (1150 + ((((!x * 19) + (!y * 31)) + (!experiment * 37)) mod 630));
        conductivity.(!cell) <- (1 + ((((!x / 7) * (!y / 5)) + !experiment) mod 4));
        cell := (!cell + 1);
      done;
      let tick = ref (0) in
      while (!tick < 32) do
        cell := 0;
        while (!cell < 2304) do
          let x = ref ((!cell mod 48)) in
          let y = ref ((!cell / 48)) in
          let here = ref (temperatures.(!cell)) in
          let update = ref (0) in
          if (!x > 0) then begin
            let conduct = ref ((conductivity.(!cell) + conductivity.((!cell - 1)))) in
            update := (!update + (!conduct * (temperatures.((!cell - 1)) - !here)));
          end else begin
            update := (!update + (3 * (500 - !here)));
          end;
          if (!x < 47) then begin
            let conduct = ref ((conductivity.(!cell) + conductivity.((!cell + 1)))) in
            update := (!update + (!conduct * (temperatures.((!cell + 1)) - !here)));
          end else begin
            update := (!update + (3 * (800 - !here)));
          end;
          if (!y > 0) then begin
            let conduct = ref ((conductivity.(!cell) + conductivity.((!cell - 48)))) in
            update := (!update + (!conduct * (temperatures.((!cell - 48)) - !here)));
          end else begin
            update := (!update + (2 * ((3200 + (((!tick * !experiment) + (!x * 31)) mod 440)) - !here)));
          end;
          if (!y < 47) then begin
            let conduct = ref ((conductivity.(!cell) + conductivity.((!cell + 48)))) in
            update := (!update + (!conduct * (temperatures.((!cell + 48)) - !here)));
          end else begin
            update := (!update + (2 * ((2940 + (((!x * !experiment) + (!tick * 17)) mod 390)) - !here)));
          end;
          next_temperature.(!cell) <- (!here + (!update / 40));
          cell := (!cell + 1);
        done;
        cell := 0;
        while (!cell < 2304) do
          temperatures.(!cell) <- next_temperature.(!cell);
          cell := (!cell + 1);
        done;
        tick := (!tick + 1);
      done;
      cell := 0;
      while (!cell < 2304) do
        digest := (mix (!digest) (temperatures.(!cell)));
        cell := (!cell + 1);
      done;
      experiment := (!experiment + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
