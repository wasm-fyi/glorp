program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages.

  integer function benchmark() result(result_value)
    integer :: queue_head(0:15)
    integer :: queue_tail(0:15)
    integer :: queue_next(0:3455)
    integer :: job_stock(0:3455)
    integer :: job_sheets(0:3455)
    integer :: job_duplex(0:3455)
    integer :: job_color(0:3455)
    integer :: machine_clock(0:95)
    integer :: machine_stock(0:95)
    integer :: machine_pages(0:95)
    integer :: digest, shift, bucket, printer, job, account, due, late, setups, cleaning, token, sheets, stock, duplex, color, winner, best_end, changed_stock, service, capabilities, setup, maintenance, throughput, start_time, release_time, finish
    digest = 17
    shift = 0
    do while (shift < 16)
      bucket = 0
      do while (bucket < 16)
        queue_head(bucket) = 0
        queue_tail(bucket) = 0
        bucket = (bucket + 1)
      end do
      printer = 0
      do while (printer < 96)
        machine_clock(printer) = mod(((printer * 19) + (shift * 7)), 28)
        machine_stock(printer) = mod((printer + shift), 8)
        machine_pages(printer) = 0
        printer = (printer + 1)
      end do
      job = 0
      do while (job < 3456)
        account = mod((((job * 193) + ((job / 17) * 87)) + (shift * 497)), 997)
        due = mod((((account * 311) + (job * 53)) + (shift * 29)), 480)
        bucket = (due / 30)
        job_stock(job) = mod((account + (job / 11)), 8)
        job_sheets(job) = (2 + mod(((account * 71) + (job * 59)), 889))
        job_duplex(job) = mod(((account / 7) + job), 3)
        job_color(job) = mod(((account * 3) + (job / 13)), 7)
        queue_next(job) = 0
        if (queue_head(bucket) == 0) then
          queue_head(bucket) = (job + 1)
        else
          queue_next((queue_tail(bucket) - 1)) = (job + 1)
        end if
        queue_tail(bucket) = (job + 1)
        job = (job + 1)
      end do
      late = 0
      setups = 0
      cleaning = 0
      bucket = 0
      do while (bucket < 16)
        token = queue_head(bucket)
        do while (token > 0)
          job = (token - 1)
          sheets = job_sheets(job)
          stock = job_stock(job)
          duplex = job_duplex(job)
          color = job_color(job)
          winner = 0
          best_end = 1000000
          changed_stock = 0
          service = 0
          printer = 0
          do while (printer < 96)
            capabilities = mod(printer, 6)
            if (((color < 4) .or. (capabilities > 1)) .and. ((duplex < 2) .or. (mod(capabilities, 3) > 0))) then
              setup = 0
              if (machine_stock(printer) /= stock) then
                setup = (9 + (stock * 2))
              end if
              maintenance = 0
              if ((machine_pages(printer) / 2600) /= ((machine_pages(printer) + sheets) / 2600)) then
                maintenance = (27 + (capabilities * 3))
              end if
              throughput = (13 + mod(((printer * 19) + (capabilities * 23)), 49))
              if (stock > 5) then
                throughput = (throughput / 2)
              end if
              start_time = machine_clock(printer)
              release_time = (bucket * 21)
              if (start_time < release_time) then
                start_time = release_time
              end if
              finish = (((start_time + setup) + maintenance) + (((sheets + throughput) - 1) / throughput))
              if (finish < best_end) then
                winner = printer
                best_end = finish
                changed_stock = setup
                service = maintenance
              end if
            end if
            printer = (printer + 1)
          end do
          if (best_end > ((bucket + 1) * 30)) then
            late = (late + (best_end - ((bucket + 1) * 30)))
          end if
          if (changed_stock > 0) then
            setups = (setups + 1)
          end if
          if (service > 0) then
            cleaning = (cleaning + 1)
          end if
          machine_clock(winner) = best_end
          machine_stock(winner) = stock
          machine_pages(winner) = (machine_pages(winner) + sheets)
          digest = mix(digest, (winner + (96 * mod(best_end, 113))))
          token = queue_next(job)
        end do
        bucket = (bucket + 1)
      end do
      digest = mix(digest, late)
      digest = mix(digest, setups)
      digest = mix(digest, cleaning)
      printer = 0
      do while (printer < 96)
        digest = mix(digest, machine_pages(printer))
        printer = (printer + 1)
      end do
      shift = (shift + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
