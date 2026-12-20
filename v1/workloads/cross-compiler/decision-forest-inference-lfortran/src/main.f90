program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.

  integer function benchmark() result(result_value)
    integer :: feature_id(0:743)
    integer :: thresholds(0:743)
    integer :: missing_direction(0:743)
    integer :: leaf_class(0:767)
    integer :: sensors(0:15)
    integer :: scores(0:7)
    integer :: digest, scenario, tree, node_id, index, leaf, observation, field, class_id, value, direction, predicted
    digest = 17
    scenario = 0
    do while (scenario < 22)
      tree = 0
      do while (tree < 24)
        node_id = 0
        do while (node_id < 31)
          index = ((tree * 31) + node_id)
          feature_id(index) = mod((((tree * 19) + (node_id * 31)) + (scenario * 13)), 16)
          thresholds(index) = (80 + mod((((index * 97) + (scenario * 83)) + ((index / 17) * 31)), 364))
          missing_direction(index) = mod((((tree * 71) + (node_id * 59)) + (scenario * 43)), 2)
          node_id = (node_id + 1)
        end do
        leaf = 0
        do while (leaf < 32)
          index = ((tree * 32) + leaf)
          leaf_class(index) = mod((((index * 13) + ((index / 19) * 17)) + (scenario * 19)), 8)
          leaf = (leaf + 1)
        end do
        tree = (tree + 1)
      end do
      observation = 0
      do while (observation < 1024)
        field = 0
        do while (field < 16)
          sensors(field) = mod((((observation * (13 + (field * 17))) + (scenario * 31)) + ((observation / 23) * 19)), 512)
          if (mod((((observation * 31) + (field * 37)) + (scenario * 23)), 43) < 8) then
            sensors(field) = (-1)
          end if
          field = (field + 1)
        end do
        class_id = 0
        do while (class_id < 8)
          scores(class_id) = 0
          class_id = (class_id + 1)
        end do
        tree = 0
        do while (tree < 24)
          node_id = 0
          do while (node_id < 31)
            index = ((tree * 31) + node_id)
            field = feature_id(index)
            value = sensors(field)
            direction = missing_direction(index)
            if (value >= 0) then
              direction = 0
              if (value > thresholds(index)) then
                direction = 1
              end if
            end if
            node_id = (((2 * node_id) + direction) + 1)
          end do
          class_id = leaf_class((((tree * 32) + node_id) - 31))
          scores(class_id) = ((scores(class_id) + 1) + mod(tree, 4))
          tree = (tree + 1)
        end do
        predicted = 0
        class_id = 1
        do while (class_id < 8)
          if (scores(class_id) > scores(predicted)) then
            predicted = class_id
          end if
          class_id = (class_id + 1)
        end do
        digest = mix(digest, ((predicted * 128) + scores(predicted)))
        observation = (observation + 1)
      end do
      scenario = (scenario + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
