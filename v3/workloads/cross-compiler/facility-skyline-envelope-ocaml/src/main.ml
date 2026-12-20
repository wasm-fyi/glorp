(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let head_at = Array.make 513 0
let next_event = Array.make 1537 0
let height_of = Array.make 1537 0
let population = Array.make 257 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let facility = ref (0) in
    while (!facility < 30) do
      let x = ref (0) in
      while (!x <= 512) do
        head_at.(!x) <- 0;
        x := (!x + 1);
      done;
      let elevation = ref (0) in
      while (!elevation <= 256) do
        population.(!elevation) <- 0;
        elevation := (!elevation + 1);
      done;
      let item = ref (0) in
      while (!item < 768) do
        let left = ref (((((!item * 131) + ((!item / 29) * 17)) + (!facility * 67)) mod 512)) in
        let right = ref (((!left + 2) + (((!item * 17) + (!facility * 23)) mod 57))) in
        if (!right > 512) then begin
          right := 512;
        end;
        elevation := (1 + ((((!item * 31) + ((!item / 17) * 7)) + (!facility * 43)) mod 256));
        let open_edge = ref (((!item * 2) + 1)) in
        let close_edge = ref ((!open_edge + 1)) in
        next_event.(!open_edge) <- head_at.(!left);
        height_of.(!open_edge) <- !elevation;
        head_at.(!left) <- !open_edge;
        next_event.(!close_edge) <- head_at.(!right);
        height_of.(!close_edge) <- !elevation;
        head_at.(!right) <- !close_edge;
        item := (!item + 1);
      done;
      x := 0;
      let peak = ref (0) in
      let previous = ref (0) in
      let filled_area = ref (0) in
      while (!x <= 512) do
        let event_id = ref (head_at.(!x)) in
        while (!event_id > 0) do
          elevation := height_of.(!event_id);
          if ((!event_id mod 2) = 1) then begin
            population.(!elevation) <- (population.(!elevation) + 1);
            if (!elevation > !peak) then begin
              peak := !elevation;
            end;
          end else begin
            population.(!elevation) <- (population.(!elevation) - 1);
          end;
          event_id := next_event.(!event_id);
        done;
        while ((!peak > 0) && (population.(!peak) = 0)) do
          peak := (!peak - 1);
        done;
        if (!peak <> !previous) then begin
          digest := (mix (!digest) (!x));
          digest := (mix (!digest) (!peak));
          previous := !peak;
        end;
        filled_area := (!filled_area + !peak);
        x := (!x + 1);
      done;
      digest := (mix (!digest) (!filled_area));
      facility := (!facility + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
