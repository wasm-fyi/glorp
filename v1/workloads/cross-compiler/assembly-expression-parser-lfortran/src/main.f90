program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Parses nested assembly expressions into checked material costs, leaf counts and component depth.

  integer function benchmark() result(result_value)
    integer :: token_stream(0:8191)
    integer :: costs(0:127)
    integer :: leaves(0:127)
    integer :: multiplier(0:127)
    integer :: digest, plant, used, batch, layers, level, count, pos, depth, most_nested, total_cost, total_leaves, token, product
    digest = 17
    plant = 0
    do while (plant < 30)
      used = 0
      batch = 0
      do while (batch < 128)
        layers = (1 + mod(((batch * 37) + (plant * 13)), 9))
        level = 0
        do while (level < layers)
          count = (1 + mod((((batch * 7) + (level * 17)) + (plant * 13)), 3))
          token_stream(used) = (1000 + count)
          token_stream((used + 1)) = (13 + mod((((batch * 19) + (level * 31)) + (plant * 43)), 113))
          used = (used + 2)
          level = (level + 1)
        end do
        level = layers
        do while (level > 0)
          level = (level - 1)
          token_stream(used) = (21 + mod((((batch * 17) + (level * 13)) + (plant * 37)), 107))
          token_stream((used + 1)) = 0
          used = (used + 2)
        end do
        batch = (batch + 1)
      end do
      pos = 0
      depth = 0
      most_nested = 0
      total_cost = 0
      total_leaves = 0
      do while (pos < used)
        token = token_stream(pos)
        if (token >= 1000) then
          costs(depth) = 0
          leaves(depth) = 0
          multiplier(depth) = (token - 1000)
          depth = (depth + 1)
          if (depth > most_nested) then
            most_nested = depth
          end if
        else if (token == 0) then
          depth = (depth - 1)
          product = (costs(depth) * multiplier(depth))
          count = (leaves(depth) * multiplier(depth))
          if (depth == 0) then
            total_cost = (total_cost + product)
            total_leaves = (total_leaves + count)
            digest = mix(digest, product)
            digest = mix(digest, count)
          else
            costs((depth - 1)) = (costs((depth - 1)) + product)
            leaves((depth - 1)) = (leaves((depth - 1)) + count)
          end if
        else
          costs((depth - 1)) = (costs((depth - 1)) + token)
          leaves((depth - 1)) = (leaves((depth - 1)) + 1)
        end if
        pos = (pos + 1)
      end do
      digest = mix(digest, mod(total_cost, 16777213))
      digest = mix(digest, total_leaves)
      digest = mix(digest, most_nested)
      plant = (plant + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
