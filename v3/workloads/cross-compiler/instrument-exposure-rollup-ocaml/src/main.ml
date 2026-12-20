(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let luminance = Array.make 20480 0
let usable = Array.make 20480 0
let tile_exposure = Array.make 80 0
let tile_saturation = Array.make 80 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 18) do
      let i = ref (0) in
      while (!i < 20480) do
        let x = ref ((!i mod 160)) in
        let y = ref ((!i / 160)) in
        luminance.(!i) <- (((((!x * 31) + (!y * 19)) + ((!x * !y) * 13)) + (((!x / 17) * !frame) * 47)) mod 1024);
        let mask_value = ref (1) in
        if (((((!x * 11) + (!y * 17)) + (!frame * 31)) mod 73) < 7) then begin
          mask_value := 0;
        end;
        usable.(!i) <- !mask_value;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 80) do
        tile_exposure.(!i) <- 0;
        tile_saturation.(!i) <- 0;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 20480) do
        let x = ref ((!i mod 160)) in
        let y = ref ((!i / 160)) in
        let tile = ref (((!x / 16) + (10 * (!y / 16)))) in
        let reading = ref (luminance.(!i)) in
        tile_exposure.(!tile) <- (tile_exposure.(!tile) + (!reading * usable.(!i)));
        if ((!reading >= 984) && (usable.(!i) > 0)) then begin
          tile_saturation.(!tile) <- (tile_saturation.(!tile) + 1);
        end;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 80) do
        digest := (mix (!digest) (tile_exposure.(!i)));
        digest := (mix (!digest) (tile_saturation.(!i)));
        i := (!i + 1);
      done;
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
