library BenchmarkApp;

{$mode objfpc}
{$B-}

var
  v_position: array[0..101] of LongInt;
  v_tangent: array[0..101] of LongInt;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest: LongInt;
  v_clip: LongInt;
  v_track: LongInt;
  v_key: LongInt;
  v_i: LongInt;
  v_frame: LongInt;
  v_elapsed: LongInt;
  v_t: LongInt;
  v_a: LongInt;
  v_b: LongInt;
  v_c: LongInt;
  v_d: LongInt;
  v_index: LongInt;
  v_value: LongInt;
begin
  FillChar(v_position, SizeOf(v_position), 0);
  FillChar(v_tangent, SizeOf(v_tangent), 0);
  v_digest := 17;
  for v_clip := 0 to (43 - 1) do begin
    for v_track := 0 to (6 - 1) do begin
      for v_key := 0 to (17 - 1) do begin
        v_i := ((v_track * 17) + v_key);
        v_position[v_i] := ((((((v_key * 43) + (v_clip * 17)) + (v_track * 51)) + ((v_key div 3) * 29)) mod 271) - 130);
        v_tangent[v_i] := (((((v_key * 11) + (v_track * 13)) + (v_clip * 17)) mod 57) - 28);
      end;
    end;
    for v_frame := 0 to (704 - 1) do begin
      v_elapsed := ((v_frame * 11) mod 704);
      v_key := (v_elapsed div 44);
      v_t := (v_elapsed mod 44);
      v_a := (((v_t * v_t) * ((2 * v_t) - (3 * 44))) + ((44 * 44) * 44));
      v_b := ((v_t * (v_t - 44)) * (v_t - 44));
      v_c := ((v_t * v_t) * ((3 * 44) - (2 * v_t)));
      v_d := ((v_t * v_t) * (v_t - 44));
      for v_track := 0 to (6 - 1) do begin
        v_index := ((v_track * 17) + v_key);
        v_value := (((((v_a * v_position[v_index]) + (v_b * v_tangent[v_index])) + (v_c * v_position[(v_index + 1)])) + (v_d * v_tangent[(v_index + 1)])) div ((44 * 44) * 44));
        v_digest := (((((v_digest * 31) + v_value) + 184) + (11 * v_track)) mod 16777213);
      end;
    end;
  end;
  Exit(v_digest);
end;

exports v_benchmark name 'benchmark';

begin
end.
