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
  data_local_minute <- newArray (0, 418) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 21) 0 :: IO (IOUArray Int Int)
  let fn_utc_offset arg_utc arg_spring arg_autumn = answer $ do
        liftIO (writeArray scratch 0 arg_utc)
        liftIO (writeArray scratch 1 arg_spring)
        liftIO (writeArray scratch 2 arg_autumn)
        liftIO (((((liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 0) (readArray scratch 1)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (readArray scratch 2))))) >>= \test -> if test /= 0 then (fmap negate (pure (240 :: Int))) else (fmap negate (pure (300 :: Int))))) >>= throwE . Returned
        pure ()
      fn_resolve arg_wall arg_spring arg_autumn arg_take_later = answer $ do
        liftIO (writeArray scratch 3 arg_wall)
        liftIO (writeArray scratch 4 arg_spring)
        liftIO (writeArray scratch 5 arg_autumn)
        liftIO (writeArray scratch 6 arg_take_later)
        liftIO $ (liftA2 (+) (readArray scratch 3) (pure (300 :: Int))) >>= writeArray scratch 7
        liftIO $ (liftA2 (+) (readArray scratch 3) (pure (240 :: Int))) >>= writeArray scratch 8
        liftIO $ (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 (+) (readArray scratch 7) (((readArray scratch 7) >>= \arg_0 -> (readArray scratch 4) >>= \arg_1 -> (readArray scratch 5) >>= \arg_2 -> fn_utc_offset arg_0 arg_1 arg_2))) (readArray scratch 3)) >>= writeArray scratch 9
        liftIO $ (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 (+) (readArray scratch 8) (((readArray scratch 8) >>= \arg_0 -> (readArray scratch 4) >>= \arg_1 -> (readArray scratch 5) >>= \arg_2 -> fn_utc_offset arg_0 arg_1 arg_2))) (readArray scratch 3)) >>= writeArray scratch 10
        ifIO (((readArray scratch 9) >>= \value -> if value == 0 then pure 0 else (fmap signum (((fmap (\value -> fromEnum (value == 0)) (readArray scratch 10)) >>= \value -> if value /= 0 then pure 1 else (fmap signum (readArray scratch 6))))))) (do
          liftIO (readArray scratch 7) >>= throwE . Returned
          pure ()) (do
          pure ())
        ifIO (readArray scratch 10) (do
          liftIO (readArray scratch 8) >>= throwE . Returned
          pure ()) (do
          pure ())
        liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 11
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (31 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
            pure ()) (do
            liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 (+) (pure (65 :: Int)) (liftA2 rem (readArray scratch 12) (pure (8 :: Int)))) (pure (1440 :: Int))) (pure (420 :: Int))) >>= writeArray scratch 13
            liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 (+) (pure (302 :: Int)) (liftA2 rem (readArray scratch 12) (pure (6 :: Int)))) (pure (1440 :: Int))) (pure (360 :: Int))) >>= writeArray scratch 14
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 15) (pure (2 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 15)) >>= writeArray scratch 15
                pure ()) (do
                liftIO $ (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 15) (pure (0 :: Int))) >>= \test -> if test /= 0 then (liftA2 (-) (readArray scratch 13) (pure (300 :: Int))) else (liftA2 (-) (readArray scratch 14) (pure (300 :: Int))))) >>= writeArray scratch 16
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 17) (pure (419 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 17)) >>= writeArray scratch 17
                    pure ()) (do
                    liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 17) (pure (119 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 17) (pure (37 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 12) (pure (9 :: Int)))) (pure (3201 :: Int))) (pure (1600 :: Int))) >>= writeArray scratch 18
                    liftIO $ liftA2 (,) (readArray scratch 17) (liftA2 (+) (readArray scratch 16) (readArray scratch 18)) >>= uncurry (writeArray data_local_minute)
                    pure ())
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 19) (pure (419 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 19)) >>= writeArray scratch 19
                    pure ()) (do
                    liftIO $ (((((readArray scratch 19) >>= readArray data_local_minute)) >>= \arg_0 -> (readArray scratch 13) >>= \arg_1 -> (readArray scratch 14) >>= \arg_2 -> (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 19) (pure (3 :: Int))) (pure (0 :: Int))) >>= \arg_3 -> fn_resolve arg_0 arg_1 arg_2 arg_3)) >>= writeArray scratch 20
                    liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 20) (pure (0 :: Int))) >>= \test -> if test /= 0 then (pure (19 :: Int)) else (liftA2 (+) (liftA2 rem (readArray scratch 20) (pure (1440 :: Int))) (pure (73 :: Int))))) >>= writeArray scratch 21
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 11) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 21) (pure (3 :: Int)))) (liftA2 rem (readArray scratch 19) (pure (17 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 11
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 11) >>= throwE . Returned
        pure ()
  fn_benchmark
