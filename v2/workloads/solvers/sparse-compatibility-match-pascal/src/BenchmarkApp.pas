library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_links: array[0..107] of LongInt;
  v_assigned: array[0..8] of LongInt;
  v_explored: array[0..8] of LongInt;

function v_augment(v_item: LongInt; v_tag: LongInt): Boolean; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_augment(v_item: LongInt; v_tag: LongInt): Boolean;
var
  v_crate: LongInt;
  v_before: LongInt;
begin
  for v_crate := 0 to (9 - 1) do begin
    if ((v_links[((v_item * 9) + v_crate)] = 0) or (v_explored[v_crate] = v_tag)) then begin
      Continue;
    end;
    v_explored[v_crate] := v_tag;
    v_before := v_assigned[v_crate];
    if ((v_before = (-1)) or v_augment(v_before, v_tag)) then begin
      v_assigned[v_crate] := v_item;
      Exit(true);
    end;
  end;
  Exit(false);
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_load: LongInt;
  v_crate: LongInt;
  v_item: LongInt;
  v_compatible: Boolean;
  generated_0: LongInt;
  v_placed: LongInt;
begin
  FillChar(v_links, SizeOf(v_links), 0);
  FillChar(v_assigned, SizeOf(v_assigned), 0);
  FillChar(v_explored, SizeOf(v_explored), 0);
  v_digest := 17;
  for v_load := 0 to (628 - 1) do begin
    for v_crate := 0 to (9 - 1) do begin
      v_assigned[v_crate] := (-1);
      v_explored[v_crate] := 0;
    end;
    for v_item := 0 to (12 - 1) do begin
      for v_crate := 0 to (9 - 1) do begin
        v_compatible := ((((((v_item * 7) + (v_crate * 19)) + (v_load * 3)) + (v_item * v_crate)) mod 43) < (6 + (((v_load div 31) + v_crate) mod 12)));
        if v_compatible then begin
          generated_0 := 1;
        end else begin
          generated_0 := 0;
        end;
        v_links[((v_item * 9) + v_crate)] := generated_0;
      end;
    end;
    v_placed := 0;
    for v_item := 0 to (12 - 1) do begin
      if v_augment(v_item, (v_item + 1)) then begin
        Inc(v_placed);
      end;
      v_digest := ((((v_digest * 31) + (7 * v_placed)) + v_item) mod 16777213);
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
