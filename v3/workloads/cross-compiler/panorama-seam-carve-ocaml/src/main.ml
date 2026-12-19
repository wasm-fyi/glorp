(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let pixels = Array.make 5120 0
let costs = Array.make 5120 0
let parents = Array.make 5120 0
let seam = Array.make 64 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let frame = ref (0) in
    while (!frame < 8) do
      let y = ref (0) in
      while (!y < 64) do
        let x = ref (0) in
        while (!x < 80) do
          pixels.(((!y * 80) + !x)) <- ((((((!x * !x) + (!y * 31)) + ((!x * !y) * 3)) + (((!x / 11) * (!y / 9)) * 17)) + (!frame * (101 + !x))) mod 256);
          x := (!x + 1);
        done;
        y := (!y + 1);
      done;
      let width = ref (80) in
      while (!width > 74) do
        y := 0;
        while (!y < 64) do
          let x = ref (0) in
          while (!x < !width) do
            let p = ref (((!y * 80) + !x)) in
            let l = ref (!p) in
            let r = ref (!p) in
            let u = ref (!p) in
            let d = ref (!p) in
            if (!x > 0) then begin
              l := (!p - 1);
            end;
            if ((!x + 1) < !width) then begin
              r := (!p + 1);
            end;
            if (!y > 0) then begin
              u := (!p - 80);
            end;
            if (!y < 63) then begin
              d := (!p + 80);
            end;
            let gx = ref ((pixels.(!r) - pixels.(!l))) in
            let gy = ref ((pixels.(!d) - pixels.(!u))) in
            let energy = ref (((!gx * !gx) + (!gy * !gy))) in
            let parent = ref (!x) in
            if (!y > 0) then begin
              if (!x > 0) then begin
                parent := (!x - 1);
              end;
              if (costs.(!u) < costs.((((!y * 80) - 80) + !parent))) then begin
                parent := !x;
              end;
              if ((!x + 1) < !width) then begin
                if (costs.((!u + 1)) < costs.((((!y * 80) - 80) + !parent))) then begin
                  parent := (!x + 1);
                end;
              end;
              energy := (!energy + costs.((((!y * 80) - 80) + !parent)));
            end;
            costs.(!p) <- !energy;
            parents.(!p) <- !parent;
            x := (!x + 1);
          done;
          y := (!y + 1);
        done;
        let best = ref (0) in
        let candidate = ref (1) in
        while (!candidate < !width) do
          if (costs.((5040 + !candidate)) < costs.((5040 + !best))) then begin
            best := !candidate;
          end;
          candidate := (!candidate + 1);
        done;
        digest := (mix (!digest) ((costs.((5040 + !best)) mod 16777213)));
        y := 64;
        while (!y > 0) do
          y := (!y - 1);
          seam.(!y) <- !best;
          best := parents.(((!y * 80) + !best));
        done;
        y := 0;
        while (!y < 64) do
          let x = ref (seam.(!y)) in
          digest := (mix (!digest) (!x));
          while ((!x + 1) < !width) do
            pixels.(((!y * 80) + !x)) <- pixels.((((!y * 80) + !x) + 1));
            x := (!x + 1);
          done;
          y := (!y + 1);
        done;
        width := (!width - 1);
      done;
      y := 0;
      while (!y < 64) do
        let x = ref (0) in
        while (!x < !width) do
          digest := (mix (!digest) (pixels.(((!y * 80) + !x))));
          x := (!x + 1);
        done;
        y := (!y + 1);
      done;
      frame := (!frame + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
