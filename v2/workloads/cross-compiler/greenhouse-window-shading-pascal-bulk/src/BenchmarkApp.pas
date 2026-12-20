library BenchmarkApp;

{$mode objfpc}

var
  v_zone_light: array[0..95] of LongInt;
  v_lighting_minutes: array[0..95] of LongInt;
  v_curtain: array[0..95] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_day, v_room, v_hour, v_shade, v_solar, v_desired, v_diffuse: LongInt;
begin
  FillChar(v_zone_light, SizeOf(v_zone_light), 0);
  FillChar(v_lighting_minutes, SizeOf(v_lighting_minutes), 0);
  FillChar(v_curtain, SizeOf(v_curtain), 0);
    v_digest := 17;
    v_day := 0;
    while (v_day < 30) do begin
      v_room := 0;
      while (v_room < 96) do begin
        v_lighting_minutes[v_room] := 0;
        v_curtain[v_room] := 0;
        v_room := (v_room + 1);
      end;
      v_hour := 0;
      while (v_hour < 112) do begin
        v_room := 0;
        while (v_room < 96) do begin
          v_shade := ((((v_room * 37) + (7 * (v_hour div 5))) + (v_day * 19)) mod 77);
          v_solar := (48 + (((v_hour * 31) + (v_day * 11)) mod 137));
          if (v_shade < 28) then begin
            v_solar := ((v_solar * (23 + v_shade)) div 63);
          end;
          v_desired := (((v_room + (3 * v_day)) mod 37) + 101);
          if ((v_solar > (v_desired + 19)) and (v_curtain[v_room] < 4)) then begin
            v_curtain[v_room] := (v_curtain[v_room] + 1);
          end else if ((v_solar < (v_desired - 12)) and (v_curtain[v_room] > 0)) then begin
            v_curtain[v_room] := (v_curtain[v_room] - 1);
          end;
          v_zone_light[v_room] := ((v_solar * (8 - v_curtain[v_room])) div 8);
          v_room := (v_room + 1);
        end;
        v_room := 0;
        while (v_room < 96) do begin
          v_diffuse := ((((v_zone_light[v_room] * 6) + v_zone_light[((v_room + 95) mod 96)]) + v_zone_light[((v_room + 1) mod 96)]) div 8);
          if (v_diffuse >= 96) then begin
            v_lighting_minutes[v_room] := (v_lighting_minutes[v_room] + 5);
          end;
          v_room := (v_room + 1);
        end;
        v_hour := (v_hour + 1);
      end;
      v_room := 0;
      while (v_room < 96) do begin
        v_digest := v_mix(v_digest, ((v_lighting_minutes[v_room] * 3) + v_curtain[v_room]));
        v_room := (v_room + 1);
      end;
      v_day := (v_day + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
