(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let change_head = Array.make 257 0
let event_next = Array.make 1025 0
let event_lower = Array.make 1025 0
let event_upper = Array.make 1025 0
let coverage_units = Array.make 192 0
let previous_mask = Array.make 192 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let zone = ref (0) in
    while (!zone < 30) do
      let x = ref (0) in
      while (!x <= 256) do
        change_head.(!x) <- 0;
        x := (!x + 1);
      done;
      let y = ref (0) in
      while (!y < 192) do
        coverage_units.(!y) <- 0;
        previous_mask.(!y) <- 0;
        y := (!y + 1);
      done;
      let item = ref (0) in
      while (!item < 512) do
        let left = ref (((((!item * 73) + ((!item / 17) * 47)) + (!zone * 37)) mod 256)) in
        let lower = ref (((((!item * 31) + ((!item / 19) * 13)) + (!zone * 71)) mod 192)) in
        let right = ref (((!left + 1) + (((!item * 19) + (!zone * 17)) mod 27))) in
        let upper = ref (((!lower + 1) + (((!item * 83) + (!zone * 41)) mod 19))) in
        if (!right > 256) then begin
          right := 256;
        end;
        if (!upper > 192) then begin
          upper := 192;
        end;
        let opening = ref (((!item * 2) + 1)) in
        let closing = ref ((!opening + 1)) in
        event_next.(!opening) <- change_head.(!left);
        event_lower.(!opening) <- !lower;
        event_upper.(!opening) <- !upper;
        change_head.(!left) <- !opening;
        event_next.(!closing) <- change_head.(!right);
        event_lower.(!closing) <- !lower;
        event_upper.(!closing) <- !upper;
        change_head.(!right) <- !closing;
        item := (!item + 1);
      done;
      let area = ref (0) in
      let perimeter = ref (0) in
      x := 0;
      while (!x <= 256) do
        let event_id = ref (change_head.(!x)) in
        while (!event_id > 0) do
          y := event_lower.(!event_id);
          let upper = ref (event_upper.(!event_id)) in
          let direction = ref (1) in
          if ((!event_id mod 2) = 0) then begin
            direction := (-(1));
          end;
          while (!y < !upper) do
            coverage_units.(!y) <- (coverage_units.(!y) + !direction);
            y := (!y + 1);
          done;
          event_id := event_next.(!event_id);
        done;
        y := 0;
        let below = ref (0) in
        while (!y < 192) do
          let state = ref (0) in
          if (coverage_units.(!y) > 0) then begin
            state := 1;
          end;
          if (!state <> !below) then begin
            perimeter := (!perimeter + 1);
          end;
          if (!state <> previous_mask.(!y)) then begin
            perimeter := (!perimeter + 1);
          end;
          previous_mask.(!y) <- !state;
          below := !state;
          area := (!area + !state);
          y := (!y + 1);
        done;
        perimeter := (!perimeter + !below);
        x := (!x + 1);
      done;
      digest := (mix (!digest) (!area));
      digest := (mix (!digest) (!perimeter));
      zone := (!zone + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
