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
  data_readings <- newArray (0, 48) 0 :: IO (IOUArray Int Int)
  data_votes <- newArray (0, 400) 0 :: IO (IOUArray Int Int)
  data_intercepts <- newArray (0, 48) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 21) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (119 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (401 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_votes)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (49 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (7 :: Int))) (readArray scratch 1)) (pure (41 :: Int))) (pure (6 :: Int))) >>= \test -> if test /= 0 then (liftA2 (+) (pure (91 :: Int)) (liftA2 rem (readArray scratch 1) (pure (17 :: Int)))) else (pure (0 :: Int)))) >>= writeArray scratch 4
                liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (+) (liftA2 (-) (liftA2 (+) (liftA2 (+) (liftA2 (+) (pure (71 :: Int)) (liftA2 rem (liftA2 (+) (readArray scratch 1) (pure (9 :: Int))) (pure (44 :: Int)))) (liftA2 quot (liftA2 (*) (readArray scratch 3) (liftA2 (+) (pure (9 :: Int)) (liftA2 rem (readArray scratch 1) (pure (53 :: Int))))) (pure (8 :: Int)))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (23 :: Int)))) (pure (11 :: Int))) (readArray scratch 4)) >>= uncurry (writeArray data_readings)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (49 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                pure ()) (do
                do
                  liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 7
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (49 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                    pure ()) (do
                    liftIO $ (liftA2 (-) (readArray scratch 7) (readArray scratch 6)) >>= writeArray scratch 8
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (4 :: Int))) (do
                      throwE ContinueFlow
                      pure ()) (do
                      pure ())
                    liftIO $ (liftA2 quot (liftA2 (*) (pure (8 :: Int)) (liftA2 (-) (((readArray scratch 7) >>= readArray data_readings)) (((readArray scratch 6) >>= readArray data_readings)))) (readArray scratch 8)) >>= writeArray scratch 9
                    liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (fmap negate (pure (200 :: Int)))) >>= \test -> if test /= 0 then (fmap negate (pure (200 :: Int))) else (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 9) (pure (200 :: Int))) >>= \test -> if test /= 0 then (pure (200 :: Int)) else (readArray scratch 9))))) >>= writeArray scratch 10
                    liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 10) (pure (200 :: Int))) (fmap (+ (1)) (((liftA2 (+) (readArray scratch 10) (pure (200 :: Int))) >>= readArray data_votes))) >>= uncurry (writeArray data_votes)
                    liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                    pure ())
                pure ())
            liftIO $ (liftA2 quot (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) (pure (2 :: Int))) >>= writeArray scratch 11
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (pure (401 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                pure ()) (do
                liftIO $ (liftA2 (+) (readArray scratch 12) (((readArray scratch 14) >>= readArray data_votes))) >>= writeArray scratch 12
                ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 12) (readArray scratch 11)) (do
                  liftIO $ (liftA2 (-) (readArray scratch 14) (pure (200 :: Int))) >>= writeArray scratch 13
                  throwE BreakFlow
                  pure ()) (do
                  pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 15) (pure (49 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 15)) >>= writeArray scratch 15
                pure ()) (do
                liftIO $ (liftA2 (-) (((readArray scratch 15) >>= readArray data_readings)) (liftA2 quot (liftA2 (*) (readArray scratch 13) (readArray scratch 15)) (pure (8 :: Int)))) >>= writeArray scratch 16
                liftIO $ (readArray scratch 15) >>= writeArray scratch 17
                whileIO (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 17) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (((liftA2 (-) (readArray scratch 17) (pure (1 :: Int))) >>= readArray data_intercepts)) (readArray scratch 16))))) (pure ()) $ do
                  liftIO $ liftA2 (,) (readArray scratch 17) (((liftA2 (-) (readArray scratch 17) (pure (1 :: Int))) >>= readArray data_intercepts)) >>= uncurry (writeArray data_intercepts)
                  liftIO $ (fmap (+ (-1)) (readArray scratch 17)) >>= writeArray scratch 17
                  pure ()
                liftIO $ liftA2 (,) (readArray scratch 17) (readArray scratch 16) >>= uncurry (writeArray data_intercepts)
                pure ())
            liftIO $ (((pure (24 :: Int)) >>= readArray data_intercepts)) >>= writeArray scratch 18
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 20
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 20) (pure (49 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 20)) >>= writeArray scratch 20
                pure ()) (do
                liftIO $ (liftA2 (-) (liftA2 (-) (((readArray scratch 20) >>= readArray data_readings)) (readArray scratch 18)) (liftA2 quot (liftA2 (*) (readArray scratch 13) (readArray scratch 20)) (pure (8 :: Int)))) >>= writeArray scratch 21
                liftIO $ (liftA2 (+) (readArray scratch 19) (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 21) (pure (0 :: Int))) >>= \test -> if test /= 0 then (fmap negate (readArray scratch 21)) else (readArray scratch 21)))) >>= writeArray scratch 19
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (11 :: Int)) (liftA2 (+) (readArray scratch 13) (pure (200 :: Int))))) (liftA2 (*) (pure (17 :: Int)) (liftA2 (+) (readArray scratch 18) (pure (1000 :: Int))))) (readArray scratch 19)) (pure (16777213 :: Int))) >>= writeArray scratch 0
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
