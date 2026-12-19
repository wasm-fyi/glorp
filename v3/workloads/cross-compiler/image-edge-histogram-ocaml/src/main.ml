(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let pixels = Array.make 12288 0
let gradient = Array.make 12288 0
let orientation = Array.make 12288 0
let histogram = Array.make 192 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let absolute x =
  try
    if (x < 0) then begin
      raise (Result ((-(x))));
    end;
    raise (Result (x));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 14) do
      let i = ref (0) in
      while (!i < 12288) do
        let x = ref ((!i mod 128)) in
        let y = ref ((!i / 128)) in
        pixels.(!i) <- (((((!x * !x) + (!y * 9)) + (!frame * 21)) + (((!x / 23) * (!y / 14)) * 71)) mod 256);
        gradient.(!i) <- 0;
        i := (!i + 1);
      done;
      i := 0;
      while (!i < 192) do
        histogram.(!i) <- 0;
        i := (!i + 1);
      done;
      let y = ref (1) in
      while (!y < 95) do
        let x = ref (1) in
        while (!x < 127) do
          let p = ref (((!y * 128) + !x)) in
          let a = ref (pixels.((!p - 129))) in
          let b = ref (pixels.((!p - 128))) in
          let c = ref (pixels.((!p - 127))) in
          let d = ref (pixels.((!p - 1))) in
          let f = ref (pixels.((!p + 1))) in
          let g = ref (pixels.((!p + 127))) in
          let h = ref (pixels.((!p + 128))) in
          let j = ref (pixels.((!p + 129))) in
          let gx = ref ((((((!c + (2 * !f)) + !j) - !a) - (2 * !d)) - !g)) in
          let gy = ref ((((((!g + (2 * !h)) + !j) - !a) - (2 * !b)) - !c)) in
          let ax = ref ((absolute (!gx))) in
          let ay = ref ((absolute (!gy))) in
          let dir = ref (0) in
          if ((!ay * 2) < !ax) then begin
            dir := 0;
          end else if ((!ax * 2) < !ay) then begin
            dir := 1;
          end else if ((!gx * !gy) >= 0) then begin
            dir := 2;
          end else begin
            dir := 3;
          end;
          orientation.(!p) <- !dir;
          gradient.(!p) <- (!ax + !ay);
          x := (!x + 1);
        done;
        y := (!y + 1);
      done;
      y := 1;
      while (!y < 95) do
        let x = ref (1) in
        while (!x < 127) do
          let p = ref (((!y * 128) + !x)) in
          let dir = ref (orientation.(!p)) in
          let offset = ref (1) in
          if (!dir = 1) then begin
            offset := 128;
          end else if (!dir = 2) then begin
            offset := 129;
          end else if (!dir = 3) then begin
            offset := 127;
          end;
          let weight = ref (gradient.(!p)) in
          if ((!weight > gradient.((!p - !offset))) && (!weight >= gradient.((!p + !offset)))) then begin
            let bin = ref ((((((!y / 16) * 8) + (!x / 16)) * 4) + !dir)) in
            histogram.(!bin) <- (histogram.(!bin) + !weight);
          end;
          x := (!x + 1);
        done;
        y := (!y + 1);
      done;
      i := 0;
      while (!i < 192) do
        digest := (mix (!digest) (histogram.(!i)));
        i := (!i + 1);
      done;
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
