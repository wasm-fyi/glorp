(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let pixels = Array.make 1728 0
let weights = Array.make 162 0
let features = Array.make 2904 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let image_id = ref (0) in
    while (!image_id < 24) do
      let pos = ref (0) in
      while (!pos < 1728) do
        let channel = ref ((!pos mod 3)) in
        let x = ref (((!pos / 3) mod 24)) in
        let y = ref ((!pos / 72)) in
        pixels.(!pos) <- (((((((!x * 71) + (!y * 43)) + (((!x / 7) * (!y / 5)) * 11)) + (!image_id * 37)) + (!channel * 53)) mod 127) - 63);
        pos := (!pos + 1);
      done;
      pos := 0;
      while (!pos < 162) do
        weights.(!pos) <- (((((!pos * 19) + (!image_id * 3)) + ((!pos / 17) * 7)) mod 17) - 8);
        pos := (!pos + 1);
      done;
      let y = ref (0) in
      while (!y < 22) do
        let x = ref (0) in
        while (!x < 22) do
          let output_channel = ref (0) in
          while (!output_channel < 6) do
            let sum = ref (((((!output_channel * 71) + (!image_id * 31)) mod 256) - 128)) in
            let channel = ref (0) in
            while (!channel < 3) do
              if ((!channel mod 2) = (!output_channel mod 2)) then begin
                let index = ref (0) in
                while (!index < 9) do
                  let source_pos = ref (((((!y + (!index / 3)) * 72) + ((!x + (!index mod 3)) * 3)) + !channel)) in
                  let filter_pos = ref ((((!output_channel * 27) + (!channel * 9)) + !index)) in
                  sum := (!sum + (pixels.(!source_pos) * weights.(!filter_pos)));
                  index := (!index + 1);
                done;
              end;
              channel := (!channel + 1);
            done;
            sum := (!sum / 16);
            if (!sum < 0) then begin
              sum := 0;
            end;
            if (!sum > 255) then begin
              sum := 255;
            end;
            features.(((((!y * 22) + !x) * 6) + !output_channel)) <- !sum;
            output_channel := (!output_channel + 1);
          done;
          x := (!x + 1);
        done;
        y := (!y + 1);
      done;
      y := 0;
      while (!y < 22) do
        let x = ref (0) in
        while (!x < 22) do
          let channel = ref (0) in
          while (!channel < 6) do
            let p = ref (((((!y * 22) + !x) * 6) + !channel)) in
            let value = ref (features.(!p)) in
            if (features.((!p + 6)) > !value) then begin
              value := features.((!p + 6));
            end;
            if (features.((!p + 132)) > !value) then begin
              value := features.((!p + 132));
            end;
            if (features.((!p + 138)) > !value) then begin
              value := features.((!p + 138));
            end;
            digest := (mix (!digest) (!value));
            channel := (!channel + 1);
          done;
          x := (!x + 2);
        done;
        y := (!y + 2);
      done;
      image_id := (!image_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
