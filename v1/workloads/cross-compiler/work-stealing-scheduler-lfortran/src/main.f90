program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.

  integer function benchmark() result(result_value)
    integer :: heads(0:7)
    integer :: tails(0:7)
    integer :: task_ids(0:8191)
    integer :: completed(0:7)
    integer :: busy_until(0:7)
    integer :: digest, execution, worker, next_task, tick_index, total, stolen, tail_pos, job, offset, victim, head_pos, duration
    digest = 17
    execution = 0
    do while (execution < 28)
      worker = 0
      do while (worker < 8)
        heads(worker) = 0
        tails(worker) = 0
        completed(worker) = 0
        busy_until(worker) = 0
        worker = (worker + 1)
      end do
      next_task = 1
      tick_index = 0
      total = 0
      stolen = 0
      do while (tick_index < 2048)
        if ((mod(tick_index, 11) == 0) .and. (next_task < 900)) then
          worker = mod(((tick_index * 71) + (execution * 13)), 8)
          tail_pos = tails(worker)
          task_ids(((worker * 1024) + tail_pos)) = next_task
          tails(worker) = (tail_pos + 1)
          next_task = (next_task + 1)
        end if
        worker = 0
        do while (worker < 8)
          if (tick_index >= busy_until(worker)) then
            job = 0
            if (heads(worker) < tails(worker)) then
              tail_pos = (tails(worker) - 1)
              job = task_ids(((worker * 1024) + tail_pos))
              tails(worker) = tail_pos
            else
              offset = 1
              do while ((offset < 8) .and. (job == 0))
                victim = mod((worker + offset), 8)
                if ((tails(victim) - heads(victim)) > 1) then
                  head_pos = heads(victim)
                  job = task_ids(((victim * 1024) + head_pos))
                  heads(victim) = (head_pos + 1)
                  stolen = (stolen + 1)
                end if
                offset = (offset + 1)
              end do
            end if
            if (job > 0) then
              duration = (1 + mod(((job * 71) + (execution * 37)), 19))
              busy_until(worker) = (tick_index + duration)
              if ((mod(((job * 31) + execution), 7) < 3) .and. (next_task < 898)) then
                tail_pos = tails(worker)
                task_ids(((worker * 1024) + tail_pos)) = next_task
                task_ids((((worker * 1024) + tail_pos) + 1)) = (next_task + 1)
                tails(worker) = (tail_pos + 2)
                next_task = (next_task + 2)
              end if
              completed(worker) = (completed(worker) + duration)
              total = (total + 1)
            end if
          end if
          worker = (worker + 1)
        end do
        tick_index = (tick_index + 1)
      end do
      digest = mix(digest, total)
      digest = mix(digest, stolen)
      worker = 0
      do while (worker < 8)
        digest = mix(digest, completed(worker))
        worker = (worker + 1)
      end do
      execution = (execution + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
