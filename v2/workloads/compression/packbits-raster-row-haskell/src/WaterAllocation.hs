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
  data_scan <- newArray (0, 509) 0 :: IO (IOUArray Int Int)
  data_packed <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 17) 0 :: IO (IOUArray Int Int)
  let fn_run_at arg_start = answer $ do
        liftIO (writeArray scratch 0 arg_start)
        liftIO $ (pure (1 :: Int)) >>= writeArray scratch 1
        whileIO (((((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (128 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (+) (readArray scratch 0) (readArray scratch 1)) (pure (510 :: Int)))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 0) >>= readArray data_scan)) (((liftA2 (+) (readArray scratch 0) (readArray scratch 1)) >>= readArray data_scan)))))) (pure ()) $ do
          liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 1) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 2
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (131 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (510 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 quot (readArray scratch 4) (pure (37 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (3 :: Int)))) (pure (7 :: Int))) >>= writeArray scratch 5
                liftIO $ liftA2 (,) (readArray scratch 4) (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (4 :: Int))) >>= \test -> if test /= 0 then (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (39 :: Int))) (liftA2 quot (readArray scratch 3) (pure (9 :: Int)))) (pure (256 :: Int))) else (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (29 :: Int)))) (liftA2 quot (readArray scratch 4) (pure (3 :: Int)))) (pure (256 :: Int))))) >>= uncurry (writeArray data_scan)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (510 :: Int))) (pure ()) $ do
              liftIO $ (((readArray scratch 6) >>= \arg_0 -> fn_run_at arg_0)) >>= writeArray scratch 8
              ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 8) (pure (3 :: Int))) (do
                liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (-) (pure (257 :: Int)) (readArray scratch 8)) >>= uncurry (writeArray data_packed)
                liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) (((readArray scratch 6) >>= readArray data_scan)) >>= uncurry (writeArray data_packed)
                liftIO $ (liftA2 (+) (readArray scratch 7) (pure (2 :: Int))) >>= writeArray scratch 7
                liftIO $ (liftA2 (+) (readArray scratch 6) (readArray scratch 8)) >>= writeArray scratch 6
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
                whileIO (((((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (pure (128 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (+) (readArray scratch 6) (readArray scratch 9)) (pure (510 :: Int)))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (((liftA2 (+) (readArray scratch 6) (readArray scratch 9)) >>= \arg_0 -> fn_run_at arg_0)) (pure (3 :: Int)))))) (pure ()) $ do
                  liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                  pure ()
                liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (-) (readArray scratch 9) (pure (1 :: Int))) >>= uncurry (writeArray data_packed)
                liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (readArray scratch 9)) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
                    pure ()) (do
                    liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 7) (readArray scratch 10)) (((liftA2 (+) (readArray scratch 6) (readArray scratch 10)) >>= readArray data_scan)) >>= uncurry (writeArray data_packed)
                    pure ())
                liftIO $ (liftA2 (+) (readArray scratch 7) (readArray scratch 9)) >>= writeArray scratch 7
                liftIO $ (liftA2 (+) (readArray scratch 6) (readArray scratch 9)) >>= writeArray scratch 6
                pure ())
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
            whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (readArray scratch 7)) (pure ()) $ do
              liftIO $ (((readArray scratch 11) >>= readArray data_packed)) >>= writeArray scratch 13
              liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
              ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 13) (pure (129 :: Int))) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (liftA2 (-) (pure (257 :: Int)) (readArray scratch 13))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                    pure ()) (do
                    liftIO $ (((readArray scratch 11) >>= readArray data_packed)) >>= writeArray scratch 15
                    ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((readArray scratch 12) >>= readArray data_scan)) (readArray scratch 15)) (do
                      liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
                      pure ()) (do
                      pure ())
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (readArray scratch 15)) (liftA2 rem (readArray scratch 12) (pure (17 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 2
                    liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                    pure ())
                liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 16) (liftA2 (+) (readArray scratch 13) (pure (1 :: Int)))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 16)) >>= writeArray scratch 16
                    pure ()) (do
                    liftIO $ (((readArray scratch 11) >>= readArray data_packed)) >>= writeArray scratch 17
                    ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((readArray scratch 12) >>= readArray data_scan)) (readArray scratch 17)) (do
                      liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
                      pure ()) (do
                      pure ())
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (readArray scratch 17)) (liftA2 rem (readArray scratch 12) (pure (17 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 2
                    liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                    liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                    pure ())
                pure ())
              pure ()
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 7) (pure (7 :: Int)))) (readArray scratch 12)) (pure (16777213 :: Int))) >>= writeArray scratch 2
            pure ())
        liftIO (readArray scratch 2) >>= throwE . Returned
        pure ()
  fn_benchmark
