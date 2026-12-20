library BenchmarkApp;

{$mode objfpc}

var
  v_queue_head: array[0..15] of LongInt;
  v_queue_tail: array[0..15] of LongInt;
  v_queue_next: array[0..3455] of LongInt;
  v_job_stock: array[0..3455] of LongInt;
  v_job_sheets: array[0..3455] of LongInt;
  v_job_duplex: array[0..3455] of LongInt;
  v_job_color: array[0..3455] of LongInt;
  v_machine_clock: array[0..95] of LongInt;
  v_machine_stock: array[0..95] of LongInt;
  v_machine_pages: array[0..95] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_shift, v_bucket, v_printer, v_job, v_account, v_due, v_late, v_setups, v_cleaning, v_token, v_sheets, v_stock, v_duplex, v_color, v_winner, v_best_end, v_changed_stock, v_service, v_capabilities, v_setup, v_maintenance, v_throughput, v_start_time, v_release_time, v_finish: LongInt;
begin
  FillChar(v_queue_head, SizeOf(v_queue_head), 0);
  FillChar(v_queue_tail, SizeOf(v_queue_tail), 0);
  FillChar(v_queue_next, SizeOf(v_queue_next), 0);
  FillChar(v_job_stock, SizeOf(v_job_stock), 0);
  FillChar(v_job_sheets, SizeOf(v_job_sheets), 0);
  FillChar(v_job_duplex, SizeOf(v_job_duplex), 0);
  FillChar(v_job_color, SizeOf(v_job_color), 0);
  FillChar(v_machine_clock, SizeOf(v_machine_clock), 0);
  FillChar(v_machine_stock, SizeOf(v_machine_stock), 0);
  FillChar(v_machine_pages, SizeOf(v_machine_pages), 0);
    v_digest := 17;
    v_shift := 0;
    while (v_shift < 16) do begin
      v_bucket := 0;
      while (v_bucket < 16) do begin
        v_queue_head[v_bucket] := 0;
        v_queue_tail[v_bucket] := 0;
        v_bucket := (v_bucket + 1);
      end;
      v_printer := 0;
      while (v_printer < 96) do begin
        v_machine_clock[v_printer] := (((v_printer * 19) + (v_shift * 7)) mod 28);
        v_machine_stock[v_printer] := ((v_printer + v_shift) mod 8);
        v_machine_pages[v_printer] := 0;
        v_printer := (v_printer + 1);
      end;
      v_job := 0;
      while (v_job < 3456) do begin
        v_account := ((((v_job * 193) + ((v_job div 17) * 87)) + (v_shift * 497)) mod 997);
        v_due := ((((v_account * 311) + (v_job * 53)) + (v_shift * 29)) mod 480);
        v_bucket := (v_due div 30);
        v_job_stock[v_job] := ((v_account + (v_job div 11)) mod 8);
        v_job_sheets[v_job] := (2 + (((v_account * 71) + (v_job * 59)) mod 889));
        v_job_duplex[v_job] := (((v_account div 7) + v_job) mod 3);
        v_job_color[v_job] := (((v_account * 3) + (v_job div 13)) mod 7);
        v_queue_next[v_job] := 0;
        if (v_queue_head[v_bucket] = 0) then begin
          v_queue_head[v_bucket] := (v_job + 1);
        end else begin
          v_queue_next[(v_queue_tail[v_bucket] - 1)] := (v_job + 1);
        end;
        v_queue_tail[v_bucket] := (v_job + 1);
        v_job := (v_job + 1);
      end;
      v_late := 0;
      v_setups := 0;
      v_cleaning := 0;
      v_bucket := 0;
      while (v_bucket < 16) do begin
        v_token := v_queue_head[v_bucket];
        while (v_token > 0) do begin
          v_job := (v_token - 1);
          v_sheets := v_job_sheets[v_job];
          v_stock := v_job_stock[v_job];
          v_duplex := v_job_duplex[v_job];
          v_color := v_job_color[v_job];
          v_winner := 0;
          v_best_end := 1000000;
          v_changed_stock := 0;
          v_service := 0;
          v_printer := 0;
          while (v_printer < 96) do begin
            v_capabilities := (v_printer mod 6);
            if (((v_color < 4) or (v_capabilities > 1)) and ((v_duplex < 2) or ((v_capabilities mod 3) > 0))) then begin
              v_setup := 0;
              if (v_machine_stock[v_printer] <> v_stock) then begin
                v_setup := (9 + (v_stock * 2));
              end;
              v_maintenance := 0;
              if ((v_machine_pages[v_printer] div 2600) <> ((v_machine_pages[v_printer] + v_sheets) div 2600)) then begin
                v_maintenance := (27 + (v_capabilities * 3));
              end;
              v_throughput := (13 + (((v_printer * 19) + (v_capabilities * 23)) mod 49));
              if (v_stock > 5) then begin
                v_throughput := (v_throughput div 2);
              end;
              v_start_time := v_machine_clock[v_printer];
              v_release_time := (v_bucket * 21);
              if (v_start_time < v_release_time) then begin
                v_start_time := v_release_time;
              end;
              v_finish := (((v_start_time + v_setup) + v_maintenance) + (((v_sheets + v_throughput) - 1) div v_throughput));
              if (v_finish < v_best_end) then begin
                v_winner := v_printer;
                v_best_end := v_finish;
                v_changed_stock := v_setup;
                v_service := v_maintenance;
              end;
            end;
            v_printer := (v_printer + 1);
          end;
          if (v_best_end > ((v_bucket + 1) * 30)) then begin
            v_late := (v_late + (v_best_end - ((v_bucket + 1) * 30)));
          end;
          if (v_changed_stock > 0) then begin
            v_setups := (v_setups + 1);
          end;
          if (v_service > 0) then begin
            v_cleaning := (v_cleaning + 1);
          end;
          v_machine_clock[v_winner] := v_best_end;
          v_machine_stock[v_winner] := v_stock;
          v_machine_pages[v_winner] := (v_machine_pages[v_winner] + v_sheets);
          v_digest := v_mix(v_digest, (v_winner + (96 * (v_best_end mod 113))));
          v_token := v_queue_next[v_job];
        end;
        v_bucket := (v_bucket + 1);
      end;
      v_digest := v_mix(v_digest, v_late);
      v_digest := v_mix(v_digest, v_setups);
      v_digest := v_mix(v_digest, v_cleaning);
      v_printer := 0;
      while (v_printer < 96) do begin
        v_digest := v_mix(v_digest, v_machine_pages[v_printer]);
        v_printer := (v_printer + 1);
      end;
      v_shift := (v_shift + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
