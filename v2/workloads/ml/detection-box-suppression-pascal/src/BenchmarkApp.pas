library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_left: array[0..111] of LongInt;
  v_top: array[0..111] of LongInt;
  v_wide: array[0..111] of LongInt;
  v_high: array[0..111] of LongInt;
  v_score: array[0..111] of LongInt;

function v_overlap(v_a: LongInt; v_b: LongInt): Boolean; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_overlap(v_a: LongInt; v_b: LongInt): Boolean;
var
  generated_0: LongInt;
  v_lo_x: LongInt;
  generated_1: LongInt;
  v_lo_y: LongInt;
  v_edge_a: LongInt;
  v_edge_b: LongInt;
  generated_2: LongInt;
  v_hi_x: LongInt;
  v_base_a: LongInt;
  v_base_b: LongInt;
  generated_3: LongInt;
  v_hi_y: LongInt;
  v_common: LongInt;
  v_combined: LongInt;
begin
  if (v_left[v_a] > v_left[v_b]) then begin
    generated_0 := v_left[v_a];
  end else begin
    generated_0 := v_left[v_b];
  end;
  v_lo_x := generated_0;
  if (v_top[v_a] > v_top[v_b]) then begin
    generated_1 := v_top[v_a];
  end else begin
    generated_1 := v_top[v_b];
  end;
  v_lo_y := generated_1;
  v_edge_a := (v_left[v_a] + v_wide[v_a]);
  v_edge_b := (v_left[v_b] + v_wide[v_b]);
  if (v_edge_a < v_edge_b) then begin
    generated_2 := v_edge_a;
  end else begin
    generated_2 := v_edge_b;
  end;
  v_hi_x := generated_2;
  v_base_a := (v_top[v_a] + v_high[v_a]);
  v_base_b := (v_top[v_b] + v_high[v_b]);
  if (v_base_a < v_base_b) then begin
    generated_3 := v_base_a;
  end else begin
    generated_3 := v_base_b;
  end;
  v_hi_y := generated_3;
  if ((v_hi_x <= v_lo_x) or (v_hi_y <= v_lo_y)) then begin
    Exit(false);
  end;
  v_common := ((v_hi_x - v_lo_x) * (v_hi_y - v_lo_y));
  v_combined := (((v_wide[v_a] * v_high[v_a]) + (v_wide[v_b] * v_high[v_b])) - v_common);
  Exit(((v_common * 5) > (2 * v_combined)));
end;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_frame: LongInt;
  v_candidate: LongInt;
  v_cluster: LongInt;
  v_iteration_0: LongInt;
  v_winner: LongInt;
  v_best: LongInt;
begin
  FillChar(v_left, SizeOf(v_left), 0);
  FillChar(v_top, SizeOf(v_top), 0);
  FillChar(v_wide, SizeOf(v_wide), 0);
  FillChar(v_high, SizeOf(v_high), 0);
  FillChar(v_score, SizeOf(v_score), 0);
  v_digest := 17;
  for v_frame := 0 to (157 - 1) do begin
    for v_candidate := 0 to (112 - 1) do begin
      v_cluster := (v_candidate mod 13);
      v_left[v_candidate] := ((((v_cluster * 71) + (v_frame * 17)) mod 190) + ((v_candidate div 13) * 2));
      v_top[v_candidate] := ((((v_cluster * 29) + (v_frame * 41)) mod 128) + ((v_candidate div 13) * 3));
      v_wide[v_candidate] := (17 + (((v_candidate * 11) + (v_frame * 7)) mod 33));
      v_high[v_candidate] := (15 + (((v_candidate * 13) + (v_frame * 17)) mod 34));
      v_score[v_candidate] := (1 + ((((v_candidate * 29) + (v_frame * 31)) + ((v_candidate div 11) * 19)) mod 1000));
    end;
    for v_iteration_0 := 0 to (112 - 1) do begin
      v_winner := (-1);
      v_best := 0;
      for v_candidate := 0 to (112 - 1) do begin
        if (v_score[v_candidate] > v_best) then begin
          v_best := v_score[v_candidate];
          v_winner := v_candidate;
        end;
      end;
      if (v_winner < 0) then begin
        Break;
      end;
      v_digest := ((((v_digest * 31) + (3 * v_winner)) + (7 * v_best)) mod 16777213);
      v_score[v_winner] := 0;
      for v_candidate := 0 to (112 - 1) do begin
        if ((v_score[v_candidate] > 0) and v_overlap(v_winner, v_candidate)) then begin
          v_score[v_candidate] := 0;
        end;
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
