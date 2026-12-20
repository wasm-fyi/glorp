(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let texels = Array.make 4096 0
let mip_one = Array.make 1024 0
let mip_two = Array.make 256 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let mip_case = ref (0) in
    while (!mip_case < 28) do
      let pos = ref (0) in
      while (!pos < 4096) do
        let x = ref ((!pos mod 64)) in
        let y = ref ((!pos / 64)) in
        texels.(!pos) <- (((((!x * 73) + (!y * 43)) + (!mip_case * 29)) + (((!x / 9) * (!y / 5)) * 67)) mod 256);
        pos := (!pos + 1);
      done;
      pos := 0;
      while (!pos < 1024) do
        let base = ref ((((!pos / 32) * 128) + ((!pos mod 32) * 2))) in
        mip_one.(!pos) <- (((((texels.(!base) + texels.((!base + 1))) + texels.((!base + 64))) + texels.((!base + 65))) + 2) / 4);
        pos := (!pos + 1);
      done;
      pos := 0;
      while (!pos < 256) do
        let base = ref ((((!pos / 16) * 64) + ((!pos mod 16) * 2))) in
        mip_two.(!pos) <- (((((mip_one.(!base) + mip_one.((!base + 1))) + mip_one.((!base + 32))) + mip_one.((!base + 33))) + 2) / 4);
        pos := (!pos + 1);
      done;
      let sample = ref (0) in
      while (!sample < 8192) do
        let x_fp = ref (((((!sample * (97 + (!mip_case mod 11))) + ((!sample / 37) * 71)) + (!mip_case * 19)) mod 4096)) in
        let y_fp = ref (((((!sample * (59 + (!mip_case mod 17))) + ((!sample / 23) * 131)) + (!mip_case * 37)) mod 4096)) in
        let level = ref (((((!sample * 13) + (!mip_case * 7)) + ((!sample / 89) * 31)) mod 3)) in
        let band = ref (64) in
        if (!level = 1) then begin
          band := 32;
        end else if (!level = 2) then begin
          band := 16;
        end;
        let scale = ref ((64 / !band)) in
        x_fp := (!x_fp / !scale);
        y_fp := (!y_fp / !scale);
        let x = ref ((!x_fp / 64)) in
        let y = ref ((!y_fp / 64)) in
        let xf = ref ((!x_fp mod 64)) in
        let yf = ref ((!y_fp mod 64)) in
        let r = ref (((!x + 1) mod !band)) in
        let b = ref (((!y + 1) mod !band)) in
        let a00 = ref (0) in
        let a01 = ref (0) in
        let a10 = ref (0) in
        let a11 = ref (0) in
        if (!level = 0) then begin
          a00 := texels.(((!y * !band) + !x));
          a01 := texels.(((!y * !band) + !r));
          a10 := texels.(((!b * !band) + !x));
          a11 := texels.(((!b * !band) + !r));
        end else if (!level = 1) then begin
          a00 := mip_one.(((!y * !band) + !x));
          a01 := mip_one.(((!y * !band) + !r));
          a10 := mip_one.(((!b * !band) + !x));
          a11 := mip_one.(((!b * !band) + !r));
        end else begin
          a00 := mip_two.(((!y * !band) + !x));
          a01 := mip_two.(((!y * !band) + !r));
          a10 := mip_two.(((!b * !band) + !x));
          a11 := mip_two.(((!b * !band) + !r));
        end;
        let top = ref (((!a00 * (64 - !xf)) + (!a01 * !xf))) in
        let bottom = ref (((!a10 * (64 - !xf)) + (!a11 * !xf))) in
        let value = ref (((((!top * (64 - !yf)) + (!bottom * !yf)) + 2048) / 4096)) in
        digest := (mix (!digest) (!value));
        sample := (!sample + 1);
      done;
      mip_case := (!mip_case + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
