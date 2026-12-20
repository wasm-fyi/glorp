library BenchmarkApp;

{$mode objfpc}

var
  v_moisture: array[0..127] of LongInt;
  v_duty: array[0..127] of LongInt;
  v_flow: array[0..127] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_weather, v_sector, v_tick, v_dry, v_rain_amount, v_delivered: LongInt;
begin
  FillChar(v_moisture, SizeOf(v_moisture), 0);
  FillChar(v_duty, SizeOf(v_duty), 0);
  FillChar(v_flow, SizeOf(v_flow), 0);
    v_digest := 17;
    v_weather := 0;
    while (v_weather < 36) do begin
      v_sector := 0;
      while (v_sector < 128) do begin
        v_duty[v_sector] := 0;
        v_flow[v_sector] := 0;
        v_sector := (v_sector + 1);
      end;
      v_sector := 0;
      while (v_sector < 128) do begin
        v_moisture[v_sector] := ((((19 * v_sector) + (23 * v_weather)) mod 213) + 310);
        v_sector := (v_sector + 1);
      end;
      v_tick := 0;
      while (v_tick < 218) do begin
        v_sector := 0;
        while (v_sector < 128) do begin
          v_dry := (((((17 * v_sector) + (11 * v_tick)) + (v_weather * 5)) mod 14) + 2);
          v_rain_amount := (((7 * v_tick) + (v_weather * 19)) mod 89);
          if (v_rain_amount < 9) then begin
            v_dry := (v_dry - 17);
          end;
          if ((v_moisture[v_sector] < 290) and (v_duty[v_sector] < 5)) then begin
            v_duty[v_sector] := (v_duty[v_sector] + 1);
          end else if ((v_moisture[v_sector] > 431) and (v_duty[v_sector] > 0)) then begin
            v_duty[v_sector] := (v_duty[v_sector] - 1);
          end;
          v_delivered := (v_duty[v_sector] * (3 + (v_sector mod 4)));
          v_flow[v_sector] := (v_flow[v_sector] + v_delivered);
          v_moisture[v_sector] := ((v_moisture[v_sector] - v_dry) + v_delivered);
          v_sector := (v_sector + 1);
        end;
        v_tick := (v_tick + 1);
      end;
      v_sector := 0;
      while (v_sector < 128) do begin
        v_digest := v_mix(v_digest, ((v_moisture[v_sector] + (v_flow[v_sector] * 3)) + v_duty[v_sector]));
        v_sector := (v_sector + 1);
      end;
      v_weather := (v_weather + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
