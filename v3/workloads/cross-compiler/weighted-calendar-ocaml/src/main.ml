(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let start = Array.make 384 0
let finish = Array.make 384 0
let reward = Array.make 384 0
let prev = Array.make 384 0
let optimum = Array.make 385 0
let take = Array.make 384 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let calendar = ref (0) in
    while (!calendar < 60) do
      let i = ref (0) in
      while (!i < 384) do
        let s = ref (((((!i * 941) + ((!i / 17) * 53)) + (!calendar * 829)) mod 4096)) in
        let e = ref (((!s + (((!i * !i) + (!calendar * 23)) mod 127)) + 1)) in
        let w = ref (((((!i * 127) + (!calendar * (!i mod 19))) mod 281) + 1)) in
        let j = ref (!i) in
        while ((!j > 0) && (finish.((!j - 1)) > !e)) do
          finish.(!j) <- finish.((!j - 1));
          reward.(!j) <- reward.((!j - 1));
          start.(!j) <- start.((!j - 1));
          j := (!j - 1);
        done;
        finish.(!j) <- !e;
        reward.(!j) <- !w;
        start.(!j) <- !s;
        i := (!i + 1);
      done;
      optimum.(0) <- 0;
      i := 0;
      while (!i < 384) do
        let lo = ref (0) in
        let hi = ref (!i) in
        while (!lo < !hi) do
          let mid = ref (((!lo + !hi) / 2)) in
          if (finish.(!mid) <= start.(!i)) then begin
            lo := (!mid + 1);
          end else begin
            hi := !mid;
          end;
        done;
        prev.(!i) <- !lo;
        let gain = ref ((reward.(!i) + optimum.(!lo))) in
        take.(!i) <- 0;
        optimum.((!i + 1)) <- optimum.(!i);
        if (!gain > optimum.(!i)) then begin
          take.(!i) <- 1;
          optimum.((!i + 1)) <- !gain;
        end;
        i := (!i + 1);
      done;
      i := 384;
      digest := (mix (!digest) (optimum.(!i)));
      while (!i > 0) do
        let j = ref ((!i - 1)) in
        if (take.(!j) <> 0) then begin
          digest := (mix (!digest) (start.(!j)));
          digest := (mix (!digest) (finish.(!j)));
          i := prev.(!j);
        end else begin
          i := !j;
        end;
      done;
      calendar := (!calendar + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
