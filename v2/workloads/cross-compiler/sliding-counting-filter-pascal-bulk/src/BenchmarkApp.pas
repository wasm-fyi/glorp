library BenchmarkApp;

{$mode objfpc}

var
  v_recent: array[0..383] of LongInt;
  v_exact: array[0..4095] of LongInt;
  v_hashed: array[0..1023] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_site, v_pos, v_packet, v_predicted, v_duplicate, v_false_positive, v_slot, v_previous_id, v_a, v_b, v_c, v_device_id: LongInt;
begin
  FillChar(v_recent, SizeOf(v_recent), 0);
  FillChar(v_exact, SizeOf(v_exact), 0);
  FillChar(v_hashed, SizeOf(v_hashed), 0);
    v_digest := 17;
    v_site := 0;
    while (v_site < 30) do begin
      v_pos := 0;
      while (v_pos < 1024) do begin
        v_hashed[v_pos] := 0;
        v_pos := (v_pos + 1);
      end;
      v_pos := 0;
      while (v_pos < 4096) do begin
        v_exact[v_pos] := 0;
        v_pos := (v_pos + 1);
      end;
      v_packet := 0;
      v_predicted := 0;
      v_duplicate := 0;
      v_false_positive := 0;
      while (v_packet < 8192) do begin
        v_slot := (v_packet mod 384);
        if (v_packet >= 384) then begin
          v_previous_id := v_recent[v_slot];
          v_a := ((((v_previous_id * 73) + ((v_previous_id div 13) * 31)) + (v_site * 29)) mod 1024);
          v_b := ((((v_previous_id * 19) + ((v_previous_id div 31) * 47)) + (v_site * 17)) mod 1024);
          v_c := ((((v_previous_id * 47) + ((v_previous_id div 11) * 73)) + (v_site * 13)) mod 1024);
          v_hashed[v_a] := (v_hashed[v_a] - 1);
          v_hashed[v_b] := (v_hashed[v_b] - 1);
          v_hashed[v_c] := (v_hashed[v_c] - 1);
          v_exact[v_previous_id] := (v_exact[v_previous_id] - 1);
        end;
        v_device_id := ((((v_packet * 193) + ((v_packet div 17) * 71)) + (v_site * 83)) mod 4096);
        if ((((v_packet * 71) + (v_site * 29)) mod 83) < 34) then begin
          v_device_id := ((((v_packet * 53) + ((v_packet div 23) * 71)) + (v_site * 17)) mod 384);
        end;
        v_a := ((((v_device_id * 73) + ((v_device_id div 13) * 31)) + (v_site * 29)) mod 1024);
        v_b := ((((v_device_id * 19) + ((v_device_id div 31) * 47)) + (v_site * 17)) mod 1024);
        v_c := ((((v_device_id * 47) + ((v_device_id div 11) * 73)) + (v_site * 13)) mod 1024);
        if ((v_hashed[v_a] > 0) and (v_hashed[v_b] > 0) and (v_hashed[v_c] > 0)) then begin
          v_predicted := (v_predicted + 1);
          if (v_exact[v_device_id] = 0) then begin
            v_false_positive := (v_false_positive + 1);
          end;
        end;
        if (v_exact[v_device_id] > 0) then begin
          v_duplicate := (v_duplicate + 1);
        end;
        v_hashed[v_a] := (v_hashed[v_a] + 1);
        v_hashed[v_b] := (v_hashed[v_b] + 1);
        v_hashed[v_c] := (v_hashed[v_c] + 1);
        v_exact[v_device_id] := (v_exact[v_device_id] + 1);
        v_recent[v_slot] := v_device_id;
        if ((v_packet mod 67) = 0) then begin
          v_digest := v_mix(v_digest, v_predicted);
          v_digest := v_mix(v_digest, v_duplicate);
          v_digest := v_mix(v_digest, v_false_positive);
        end;
        v_packet := (v_packet + 1);
      end;
      v_digest := v_mix(v_digest, v_predicted);
      v_digest := v_mix(v_digest, v_duplicate);
      v_digest := v_mix(v_digest, v_false_positive);
      v_site := (v_site + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
