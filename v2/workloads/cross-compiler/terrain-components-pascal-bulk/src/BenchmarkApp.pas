library BenchmarkApp;

{$mode objfpc}

var
  v_label: array[0..9599] of LongInt;
  v_size: array[0..9599] of LongInt;
  v_mins: array[0..9599] of LongInt;
  v_maxs: array[0..9599] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_root(v_x: LongInt): LongInt; forward;
function v_merge(v_first: LongInt; v_second: LongInt): LongInt; forward;
function v_land(v_p: LongInt; v_season: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_root(v_x: LongInt): LongInt;
var
  v_node: LongInt;
begin
    v_node := v_x;
    while (v_label[v_node] <> v_node) do begin
      v_label[v_node] := v_label[v_label[v_node]];
      v_node := v_label[v_node];
    end;
    Exit(v_node);
  end;

function v_merge(v_first: LongInt; v_second: LongInt): LongInt;
var
  v_a, v_b, v_temp: LongInt;
begin
    v_a := v_root(v_first);
    v_b := v_root(v_second);
    if (v_a <> v_b) then begin
      if ((v_size[v_b] > v_size[v_a]) or ((v_size[v_b] = v_size[v_a]) and (v_b < v_a))) then begin
        v_temp := v_a;
        v_a := v_b;
        v_b := v_temp;
      end;
      v_label[v_b] := v_a;
      v_size[v_a] := (v_size[v_a] + v_size[v_b]);
      if (v_mins[v_b] < v_mins[v_a]) then begin
        v_mins[v_a] := v_mins[v_b];
      end;
      if (v_maxs[v_b] > v_maxs[v_a]) then begin
        v_maxs[v_a] := v_maxs[v_b];
      end;
    end;
    Exit(0);
  end;

function v_land(v_p: LongInt; v_season: LongInt): LongInt;
var
  v_x, v_y: LongInt;
begin
    v_x := (v_p mod 120);
    v_y := (v_p div 120);
    Exit(((((((v_x div 9) * (v_y div 7)) * 5) + ((((v_x * 79) + (v_y * 43)) + (v_season * 37)) mod 53)) mod 37) div 17));
  end;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_season, v_p, v_h, v_r: LongInt;
begin
  FillChar(v_label, SizeOf(v_label), 0);
  FillChar(v_size, SizeOf(v_size), 0);
  FillChar(v_mins, SizeOf(v_mins), 0);
  FillChar(v_maxs, SizeOf(v_maxs), 0);
    v_digest := 17;
    v_season := 0;
    while (v_season < 30) do begin
      v_p := 0;
      while (v_p < 9600) do begin
        v_label[v_p] := v_p;
        v_size[v_p] := 1;
        v_mins[v_p] := v_p;
        v_maxs[v_p] := v_p;
        v_p := (v_p + 1);
      end;
      v_p := 0;
      while (v_p < 9600) do begin
        v_h := v_land(v_p, v_season);
        if (v_h <> 0) then begin
          if (((v_p mod 120) <> 0) and (v_land((v_p - 1), v_season) = v_h)) then begin
            v_merge(v_p, (v_p - 1));
          end;
          if ((v_p >= 120) and (v_land((v_p - 120), v_season) = v_h)) then begin
            v_merge(v_p, (v_p - 120));
          end;
        end;
        v_p := (v_p + 1);
      end;
      v_p := 0;
      while (v_p < 9600) do begin
        if (v_land(v_p, v_season) <> 0) then begin
          v_r := v_root(v_p);
          if (v_p = v_mins[v_r]) then begin
            v_digest := v_mix(v_digest, v_p);
            v_digest := v_mix(v_digest, v_size[v_r]);
            v_digest := v_mix(v_digest, v_maxs[v_r]);
          end;
        end;
        v_p := (v_p + 1);
      end;
      v_season := (v_season + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
