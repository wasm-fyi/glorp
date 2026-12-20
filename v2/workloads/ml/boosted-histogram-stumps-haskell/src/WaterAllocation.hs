{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (ExceptT, catchE, runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.Bits ((.&.), (.|.), xor, shiftL, shiftR, complement)
import Data.Word (Word32)
import System.Mem (performGC)

data Flow = Returned Int | BreakFlow | ContinueFlow
type App = ExceptT Flow IO

answer :: App () -> IO Int
answer action = do
  outcome <- runExceptT action
  pure $ case outcome of
    Left (Returned value) -> value
    Right () -> 0
    _ -> error "Unexpected exit outside a loop"

whileIO :: IO Int -> App () -> App () -> App ()
whileIO condition step body = do
  active <- liftIO condition
  when (active /= 0) $ do
    more <- catchE (body >> pure True) $ \flow -> case flow of
      BreakFlow -> pure False
      ContinueFlow -> pure True
      Returned value -> throwE (Returned value)
    when more (step >> whileIO condition step body)

ifIO :: IO Int -> App () -> App () -> App ()
ifIO condition yes no = do
  decision <- liftIO condition
  if decision /= 0 then yes else no

foreign export ccall benchmark :: IO Word32

benchmark :: IO Word32
benchmark = do
  value <- program
  value `seq` performGC
  pure (fromIntegral value)

program :: IO Int
program = do
  data_features <- newArray (0, 2303) 0 :: IO (IOUArray Int Int)
  data_prediction <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_residual <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_targets <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_bins <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  data_counts <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 26) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (23 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (384 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_prediction)
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (6 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                    pure ()) (do
                    liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (6 :: Int))) (readArray scratch 3)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (liftA2 (+) (pure (17 :: Int)) (liftA2 (*) (readArray scratch 3) (pure (12 :: Int))))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (liftA2 (+) (pure (29 :: Int)) (liftA2 (*) (readArray scratch 3) (pure (3 :: Int))))) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 3) (pure (7 :: Int)))) (pure (32 :: Int))) >>= uncurry (writeArray data_features)
                    pure ())
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (6 :: Int))) (pure (2 :: Int))) >>= readArray data_features)) >>= writeArray scratch 4
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (6 :: Int))) (pure (4 :: Int))) >>= readArray data_features)) >>= writeArray scratch 5
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (6 :: Int))) (pure (5 :: Int))) >>= readArray data_features)) >>= writeArray scratch 6
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 4)) (liftA2 (*) (pure (3 :: Int)) (readArray scratch 5))) (readArray scratch 6)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (51 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (23 :: Int)))) (pure (11 :: Int))) >>= uncurry (writeArray data_targets)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (28 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (pure (384 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 9) (liftA2 (-) (((readArray scratch 9) >>= readArray data_targets)) (((readArray scratch 9) >>= readArray data_prediction))) >>= uncurry (writeArray data_residual)
                    liftIO $ (liftA2 (+) (readArray scratch 8) (((readArray scratch 9) >>= readArray data_residual))) >>= writeArray scratch 8
                    pure ())
                liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 10
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 15) (pure (6 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 15)) >>= writeArray scratch 15
                    pure ()) (do
                    do
                      liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
                      whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 16) (pure (32 :: Int))) (do
                        liftIO $ (fmap (+ (1)) (readArray scratch 16)) >>= writeArray scratch 16
                        pure ()) (do
                        liftIO $ liftA2 (,) (readArray scratch 16) (pure (0 :: Int)) >>= uncurry (writeArray data_bins)
                        liftIO $ liftA2 (,) (readArray scratch 16) (pure (0 :: Int)) >>= uncurry (writeArray data_counts)
                        pure ())
                    do
                      liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
                      whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 17) (pure (384 :: Int))) (do
                        liftIO $ (fmap (+ (1)) (readArray scratch 17)) >>= writeArray scratch 17
                        pure ()) (do
                        liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 17) (pure (6 :: Int))) (readArray scratch 15)) >>= readArray data_features)) >>= writeArray scratch 18
                        liftIO $ liftA2 (,) (readArray scratch 18) (liftA2 (+) (((readArray scratch 18) >>= readArray data_bins)) (((readArray scratch 17) >>= readArray data_residual))) >>= uncurry (writeArray data_bins)
                        liftIO $ liftA2 (,) (readArray scratch 18) (fmap (+ (1)) (((readArray scratch 18) >>= readArray data_counts))) >>= uncurry (writeArray data_counts)
                        pure ())
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 20
                    do
                      liftIO $ (pure (0 :: Int)) >>= writeArray scratch 21
                      whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 21) (pure (31 :: Int))) (do
                        liftIO $ (fmap (+ (1)) (readArray scratch 21)) >>= writeArray scratch 21
                        pure ()) (do
                        liftIO $ (liftA2 (+) (readArray scratch 19) (((readArray scratch 21) >>= readArray data_bins))) >>= writeArray scratch 19
                        liftIO $ (liftA2 (+) (readArray scratch 20) (((readArray scratch 21) >>= readArray data_counts))) >>= writeArray scratch 20
                        liftIO $ (liftA2 (-) (pure (384 :: Int)) (readArray scratch 20)) >>= writeArray scratch 22
                        ifIO (((liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 20) (pure (12 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 22) (pure (12 :: Int)))))) (do
                          liftIO $ (liftA2 (-) (readArray scratch 8) (readArray scratch 19)) >>= writeArray scratch 23
                          liftIO $ (liftA2 (+) (liftA2 quot (liftA2 (*) (readArray scratch 19) (readArray scratch 19)) (liftA2 (+) (readArray scratch 20) (pure (7 :: Int)))) (liftA2 quot (liftA2 (*) (readArray scratch 23) (readArray scratch 23)) (liftA2 (+) (readArray scratch 22) (pure (7 :: Int))))) >>= writeArray scratch 24
                          ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 24) (readArray scratch 10)) (do
                            liftIO $ (readArray scratch 24) >>= writeArray scratch 10
                            liftIO $ (readArray scratch 15) >>= writeArray scratch 11
                            liftIO $ (readArray scratch 21) >>= writeArray scratch 12
                            liftIO $ (liftA2 quot (readArray scratch 19) (liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 20)) (pure (7 :: Int)))) >>= writeArray scratch 13
                            liftIO $ (liftA2 quot (readArray scratch 23) (liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 22)) (pure (7 :: Int)))) >>= writeArray scratch 14
                            pure ()) (do
                            pure ())
                          pure ()) (do
                          pure ())
                        pure ())
                    pure ())
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 25
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 25) (pure (384 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 25)) >>= writeArray scratch 25
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 25) (liftA2 (+) (((readArray scratch 25) >>= readArray data_prediction)) (((liftA2 (\a b -> fromEnum ((<=) a b)) (((liftA2 (+) (liftA2 (*) (readArray scratch 25) (pure (6 :: Int))) (readArray scratch 11)) >>= readArray data_features)) (readArray scratch 12)) >>= \test -> if test /= 0 then (readArray scratch 13) else (readArray scratch 14)))) >>= uncurry (writeArray data_prediction)
                    pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 rem (readArray scratch 10) (pure (2119 :: Int)))) (liftA2 (*) (readArray scratch 11) (pure (71 :: Int)))) (readArray scratch 12)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 26
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 26) (pure (384 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 26)) >>= writeArray scratch 26
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (pure (101 :: Int))) (((readArray scratch 26) >>= readArray data_prediction))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
