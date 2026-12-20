(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let coordinates_y = Array.make 512 0
let selected = Array.make 512 0
let stack_left = Array.make 512 0
let stack_right = Array.make 512 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let survey = ref (0) in
    while (!survey < 42) do
      let point = ref (0) in
      while (!point < 512) do
        let phase = ref (((!point * (3 + (!survey mod 5))) mod 190)) in
        if (!phase >= 95) then begin
          phase := (190 - !phase);
        end;
        coordinates_y.(!point) <- ((!phase * (2 + ((!point / 113) mod 3))) + (((!point * 19) + (!survey * 23)) mod 27));
        selected.(!point) <- 0;
        point := (!point + 1);
      done;
      selected.(0) <- 1;
      selected.(511) <- 1;
      stack_left.(0) <- 0;
      stack_right.(0) <- 511;
      let depth = ref (1) in
      let tolerance = ref ((4 + (!survey mod 14))) in
      while (!depth > 0) do
        depth := (!depth - 1);
        let left = ref (stack_left.(!depth)) in
        let right = ref (stack_right.(!depth)) in
        let dy = ref ((coordinates_y.(!right) - coordinates_y.(!left))) in
        let dx = ref ((!right - !left)) in
        let scale = ref ((!dx + !dy)) in
        if (!dy < 0) then begin
          scale := (!dx - !dy);
        end;
        let furthest = ref (0) in
        let error_value = ref ((!scale * !tolerance)) in
        point := (!left + 1);
        while (!point < !right) do
          let vertical = ref ((coordinates_y.(!point) - coordinates_y.(!left))) in
          let cross = ref (((!vertical * !dx) - ((!point - !left) * !dy))) in
          if (!cross < 0) then begin
            cross := (0 - !cross);
          end;
          if (!cross > !error_value) then begin
            error_value := !cross;
            furthest := !point;
          end;
          point := (!point + 1);
        done;
        if (!furthest > 0) then begin
          selected.(!furthest) <- 1;
          stack_left.(!depth) <- !left;
          stack_right.(!depth) <- !furthest;
          stack_left.((!depth + 1)) <- !furthest;
          stack_right.((!depth + 1)) <- !right;
          depth := (!depth + 2);
        end;
      done;
      point := 0;
      while (!point < 512) do
        if (selected.(!point) = 1) then begin
          digest := (mix (!digest) (!point));
          digest := (mix (!digest) (coordinates_y.(!point)));
        end;
        point := (!point + 1);
      done;
      survey := (!survey + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
