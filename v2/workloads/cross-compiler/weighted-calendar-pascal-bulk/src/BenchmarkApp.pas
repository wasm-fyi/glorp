library BenchmarkApp;

{$mode objfpc}

var
  v_start: array[0..383] of LongInt;
  v_finish: array[0..383] of LongInt;
  v_reward: array[0..383] of LongInt;
  v_prev: array[0..383] of LongInt;
  v_optimum: array[0..384] of LongInt;
  v_take: array[0..383] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_calendar, v_i, v_s, v_e, v_w, v_j, v_lo, v_hi, v_mid, v_gain: LongInt;
begin
  FillChar(v_start, SizeOf(v_start), 0);
  FillChar(v_finish, SizeOf(v_finish), 0);
  FillChar(v_reward, SizeOf(v_reward), 0);
  FillChar(v_prev, SizeOf(v_prev), 0);
  FillChar(v_optimum, SizeOf(v_optimum), 0);
  FillChar(v_take, SizeOf(v_take), 0);
    v_digest := 17;
    v_calendar := 0;
    while (v_calendar < 60) do begin
      v_i := 0;
      while (v_i < 384) do begin
        v_s := ((((v_i * 941) + ((v_i div 17) * 53)) + (v_calendar * 829)) mod 4096);
        v_e := ((v_s + (((v_i * v_i) + (v_calendar * 23)) mod 127)) + 1);
        v_w := ((((v_i * 127) + (v_calendar * (v_i mod 19))) mod 281) + 1);
        v_j := v_i;
        while ((v_j > 0) and (v_finish[(v_j - 1)] > v_e)) do begin
          v_finish[v_j] := v_finish[(v_j - 1)];
          v_reward[v_j] := v_reward[(v_j - 1)];
          v_start[v_j] := v_start[(v_j - 1)];
          v_j := (v_j - 1);
        end;
        v_finish[v_j] := v_e;
        v_reward[v_j] := v_w;
        v_start[v_j] := v_s;
        v_i := (v_i + 1);
      end;
      v_optimum[0] := 0;
      v_i := 0;
      while (v_i < 384) do begin
        v_lo := 0;
        v_hi := v_i;
        while (v_lo < v_hi) do begin
          v_mid := ((v_lo + v_hi) div 2);
          if (v_finish[v_mid] <= v_start[v_i]) then begin
            v_lo := (v_mid + 1);
          end else begin
            v_hi := v_mid;
          end;
        end;
        v_prev[v_i] := v_lo;
        v_gain := (v_reward[v_i] + v_optimum[v_lo]);
        v_take[v_i] := 0;
        v_optimum[(v_i + 1)] := v_optimum[v_i];
        if (v_gain > v_optimum[v_i]) then begin
          v_take[v_i] := 1;
          v_optimum[(v_i + 1)] := v_gain;
        end;
        v_i := (v_i + 1);
      end;
      v_i := 384;
      v_digest := v_mix(v_digest, v_optimum[v_i]);
      while (v_i > 0) do begin
        v_j := (v_i - 1);
        if (v_take[v_j] <> 0) then begin
          v_digest := v_mix(v_digest, v_start[v_j]);
          v_digest := v_mix(v_digest, v_finish[v_j]);
          v_i := v_prev[v_j];
        end else begin
          v_i := v_j;
        end;
      end;
      v_calendar := (v_calendar + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
