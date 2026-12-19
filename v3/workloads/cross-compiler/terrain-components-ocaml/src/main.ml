(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let label = Array.make 9600 0
let size = Array.make 9600 0
let mins = Array.make 9600 0
let maxs = Array.make 9600 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let root x =
  try
    let node = ref (x) in
    while (label.(!node) <> !node) do
      label.(!node) <- label.(label.(!node));
      node := label.(!node);
    done;
    raise (Result (!node));
    0
  with Result n -> n

let merge first second =
  try
    let a = ref ((root (first))) in
    let b = ref ((root (second))) in
    if (!a <> !b) then begin
      if ((size.(!b) > size.(!a)) || ((size.(!b) = size.(!a)) && (!b < !a))) then begin
        let temp = ref (!a) in
        a := !b;
        b := !temp;
      end;
      label.(!b) <- !a;
      size.(!a) <- (size.(!a) + size.(!b));
      if (mins.(!b) < mins.(!a)) then begin
        mins.(!a) <- mins.(!b);
      end;
      if (maxs.(!b) > maxs.(!a)) then begin
        maxs.(!a) <- maxs.(!b);
      end;
    end;
    raise (Result (0));
    0
  with Result n -> n

let elevation p season =
  try
    let x = ref ((p mod 120)) in
    let y = ref ((p / 120)) in
    raise (Result (((((((!x / 9) * (!y / 7)) * 5) + ((((!x * 79) + (!y * 43)) + (season * 37)) mod 53)) mod 37) / 17)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let season = ref (0) in
    while (!season < 30) do
      let p = ref (0) in
      while (!p < 9600) do
        label.(!p) <- !p;
        size.(!p) <- 1;
        mins.(!p) <- !p;
        maxs.(!p) <- !p;
        p := (!p + 1);
      done;
      p := 0;
      while (!p < 9600) do
        let h = ref ((elevation (!p) (!season))) in
        if (!h <> 0) then begin
          if (((!p mod 120) <> 0) && ((elevation ((!p - 1)) (!season)) = !h)) then begin
            ignore (merge (!p) ((!p - 1)));
          end;
          if ((!p >= 120) && ((elevation ((!p - 120)) (!season)) = !h)) then begin
            ignore (merge (!p) ((!p - 120)));
          end;
        end;
        p := (!p + 1);
      done;
      p := 0;
      while (!p < 9600) do
        if ((elevation (!p) (!season)) <> 0) then begin
          let r = ref ((root (!p))) in
          if (!p = mins.(!r)) then begin
            digest := (mix (!digest) (!p));
            digest := (mix (!digest) (size.(!r)));
            digest := (mix (!digest) (maxs.(!r)));
          end;
        end;
        p := (!p + 1);
      done;
      season := (!season + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
