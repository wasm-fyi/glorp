"""Reference split enumeration by direct membership, with integer shrinkage."""

def toward_zero(numerator, denominator):
    return (1 if numerator >= 0 else -1) * (abs(numerator) // denominator)

checksum = 17
for partition in range(23):
    columns = [[(row*(17+12*f) + (row//(29+3*f))*13 + partition*31 + f*7) % 32
                for row in range(384)] for f in range(6)]
    truth = [2*t + 3*i + s + (51*row+13*partition) % 23 - 11
             for row,(t,i,s) in enumerate(zip(columns[2],columns[4],columns[5]))]
    masks = [[(tuple(row for row,x in enumerate(column) if x <= threshold),
               tuple(row for row,x in enumerate(column) if x > threshold))
              for threshold in range(31)] for column in columns]
    prediction = [0]*384
    for _ in range(28):
        differences = [y - p for y,p in zip(truth,prediction)]
        best = None
        for feature, splits in enumerate(masks):
            for threshold, (left, right) in enumerate(splits):
                if min(len(left),len(right)) < 12:
                    continue
                summand_left = sum(differences[row] for row in left)
                summand_right = sum(differences[row] for row in right)
                gain = summand_left**2 // (len(left)+7) + summand_right**2 // (len(right)+7)
                if best is None or gain > best[0]:
                    best = gain,feature,threshold,left,right,summand_left,summand_right
        gain, feature, threshold, left, right, lsum, rsum = best
        for cohort,total in ((left,lsum),(right,rsum)):
            change = toward_zero(total,2*len(cohort)+7)
            for row in cohort:
                prediction[row] += change
        checksum = (31*checksum + gain % 2119 + 71*feature + threshold) % 16777213
    for prediction_value in prediction:
        checksum = (31*checksum + 101 + prediction_value) % 16777213
print(checksum)
