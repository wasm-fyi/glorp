program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.

  integer function benchmark() result(result_value)
    integer :: dependency_left(0:1359)
    integer :: dependency_right(0:1359)
    integer :: invalidation(0:1359)
    integer :: visited_pass(0:1359)
    integer :: job_duration(0:1359)
    integer :: schedule(0:1359)
    integer :: digest, checkout_id, node_id, stage, parent_base, stripe, update, leaf, lower, wave, changed, left, right, duration, delay
    digest = 17
    checkout_id = 0
    do while (checkout_id < 24)
      node_id = 0
      do while (node_id < 1360)
        stage = (node_id / 16)
        if (stage == 0) then
          dependency_left(node_id) = node_id
          dependency_right(node_id) = node_id
        else
          parent_base = ((stage - 1) * 16)
          stripe = mod(((node_id * 31) + (checkout_id * 17)), 16)
          dependency_left(node_id) = (parent_base + stripe)
          dependency_right(node_id) = (parent_base + mod(((stripe + 1) + mod(stage, 11)), 16))
        end if
        invalidation(node_id) = 0
        visited_pass(node_id) = 0
        schedule(node_id) = 0
        job_duration(node_id) = (1 + mod((((node_id * 47) + (checkout_id * 31)) + (stage * 17)), 59))
        node_id = (node_id + 1)
      end do
      update = 0
      do while (update < 4)
        leaf = mod((((checkout_id * 31) + (update * 47)) + (update / 7)), 16)
        invalidation(leaf) = (update + 1)
        lower = (16 + mod(((checkout_id * 71) + (update * 13)), 640))
        invalidation(lower) = (update + 1)
        wave = 0
        changed = 1
        do while (changed > 0)
          changed = 0
          node_id = 1360
          do while (node_id > 16)
            node_id = (node_id - 1)
            if (invalidation(node_id) < (update + 1)) then
              left = dependency_left(node_id)
              right = dependency_right(node_id)
              if ((invalidation(left) == (update + 1)) .or. (invalidation(right) == (update + 1))) then
                invalidation(node_id) = (update + 1)
                visited_pass(node_id) = (wave + 1)
                changed = (changed + 1)
              end if
            end if
          end do
          wave = (wave + 1)
        end do
        node_id = 0
        duration = 0
        do while (node_id < 1360)
          if (invalidation(node_id) == (update + 1)) then
            delay = 0
            if (node_id >= 16) then
              left = dependency_left(node_id)
              right = dependency_right(node_id)
              if (invalidation(left) == (update + 1)) then
                delay = schedule(left)
              end if
              if ((invalidation(right) == (update + 1)) .and. (schedule(right) > delay)) then
                delay = schedule(right)
              end if
            end if
            duration = (delay + job_duration(node_id))
            schedule(node_id) = duration
            digest = mix(digest, ((17 * duration) + visited_pass(node_id)))
            visited_pass(node_id) = 0
          end if
          node_id = (node_id + 1)
        end do
        digest = mix(digest, wave)
        update = (update + 1)
      end do
      checkout_id = (checkout_id + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
