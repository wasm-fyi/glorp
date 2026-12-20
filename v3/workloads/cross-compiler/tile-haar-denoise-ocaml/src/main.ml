(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let image = Array.make 4096 0
let lifting = Array.make 64 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let tile = ref (0) in
    while (!tile < 28) do
      let pos = ref (0) in
      while (!pos < 4096) do
        let y = ref ((!pos / 64)) in
        let x = ref ((!pos mod 64)) in
        image.(!pos) <- ((((((!x * 13) + (!y * 17)) + (((!x / 9) * (!y / 13)) * 71)) + (!tile * 19)) mod 257) + ((((!x * !y) * 31) + !tile) mod 23));
        pos := (!pos + 1);
      done;
      let span = ref (64) in
      while (!span > 8) do
        let axis = ref (0) in
        while (!axis < 2) do
          let scan = ref (0) in
          while (!scan < !span) do
            let starting = ref ((!scan * 64)) in
            let stride = ref (1) in
            if (!axis = 1) then begin
              starting := !scan;
              stride := 64;
            end;
            let pair = ref (0) in
            let half = ref ((!span / 2)) in
            while (!pair < !half) do
              let p = ref ((!starting + ((!pair * 2) * !stride))) in
              let a = ref (image.(!p)) in
              let d = ref ((image.((!p + !stride)) - !a)) in
              lifting.(!pair) <- (!a + (!d / 2));
              lifting.((!pair + !half)) <- !d;
              pair := (!pair + 1);
            done;
            let pixel = ref (0) in
            while (!pixel < !span) do
              image.((!starting + (!pixel * !stride))) <- lifting.(!pixel);
              pixel := (!pixel + 1);
            done;
            scan := (!scan + 1);
          done;
          axis := (!axis + 1);
        done;
        span := (!span / 2);
      done;
      pos := 0;
      while (!pos < 4096) do
        if (((!pos / 64) >= 8) || ((!pos mod 64) >= 8)) then begin
          let detail = ref (image.(!pos)) in
          if ((!detail > (-(13))) && (!detail < 13)) then begin
            image.(!pos) <- 0;
          end;
        end;
        pos := (!pos + 1);
      done;
      span := 16;
      while (!span <= 64) do
        let axis = ref (0) in
        while (!axis < 2) do
          let scan = ref (0) in
          while (!scan < !span) do
            let starting = ref (!scan) in
            let stride = ref (64) in
            if (!axis = 1) then begin
              starting := (!scan * 64);
              stride := 1;
            end;
            let pair = ref (0) in
            let half = ref ((!span / 2)) in
            while (!pair < !half) do
              let avg = ref (image.((!starting + (!pair * !stride)))) in
              let d = ref (image.((!starting + ((!pair + !half) * !stride)))) in
              let a = ref ((!avg - (!d / 2))) in
              lifting.((2 * !pair)) <- !a;
              lifting.(((2 * !pair) + 1)) <- (!a + !d);
              pair := (!pair + 1);
            done;
            let pixel = ref (0) in
            while (!pixel < !span) do
              image.((!starting + (!pixel * !stride))) <- lifting.(!pixel);
              pixel := (!pixel + 1);
            done;
            scan := (!scan + 1);
          done;
          axis := (!axis + 1);
        done;
        span := (!span * 2);
      done;
      pos := 0;
      while (!pos < 4096) do
        digest := (mix (!digest) ((image.(!pos) + 1024)));
        pos := (!pos + 1);
      done;
      tile := (!tile + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
