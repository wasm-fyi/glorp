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
  data_temperature <- newArray (0, 1343) 0 :: IO (IOUArray Int Int)
  data_quantity <- newArray (0, 1343) 0 :: IO (IOUArray Int Int)
  data_age <- newArray (0, 1343) 0 :: IO (IOUArray Int Int)
  data_spoiled <- newArray (0, 1343) 0 :: IO (IOUArray Int Int)
  data_shipped <- newArray (0, 1343) 0 :: IO (IOUArray Int Int)
  data_budget <- newArray (0, 23) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  let fn_lesser arg_first arg_second = answer $ do
        liftIO (writeArray scratch 0 arg_first)
        liftIO (writeArray scratch 1 arg_second)
        liftIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (readArray scratch 1)) >>= \test -> if test /= 0 then (readArray scratch 0) else (readArray scratch 1))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (1344 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (10 :: Int)) (liftA2 rem (liftA2 (*) (pure (11 :: Int)) (readArray scratch 2)) (pure (21 :: Int)))) >>= uncurry (writeArray data_temperature)
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (30 :: Int)) (liftA2 rem (liftA2 (*) (pure (19 :: Int)) (readArray scratch 2)) (pure (65 :: Int)))) >>= uncurry (writeArray data_quantity)
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (readArray scratch 2) (pure (7 :: Int))) >>= uncurry (writeArray data_age)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_spoiled)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_shipped)
            pure ())
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 3
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (72 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (24 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (pure (130 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (37 :: Int)) (readArray scratch 5)) (liftA2 (*) (pure (29 :: Int)) (readArray scratch 4))) (pure (613 :: Int)))) >>= uncurry (writeArray data_budget)
                pure ())
            liftIO $ (liftA2 (+) (pure (17 :: Int)) (readArray scratch 4)) >>= writeArray scratch 6
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (1344 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                pure ()) (do
                liftIO $ (liftA2 rem (readArray scratch 7) (pure (24 :: Int))) >>= writeArray scratch 8
                liftIO $ (liftA2 (+) (pure (11 :: Int)) (liftA2 rem (readArray scratch 7) (pure (13 :: Int)))) >>= writeArray scratch 9
                liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (((readArray scratch 7) >>= readArray data_temperature)) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 8)) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 4))) (((readArray scratch 7) >>= readArray data_quantity))) (pure (15 :: Int))) (liftA2 quot (((readArray scratch 7) >>= readArray data_quantity)) (pure (24 :: Int))))) >>= uncurry (writeArray data_temperature)
                liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 7) >>= readArray data_temperature)) (readArray scratch 9)) >>= \test -> if test /= 0 then (liftA2 (-) (((readArray scratch 7) >>= readArray data_temperature)) (readArray scratch 9)) else (pure (0 :: Int)))) >>= writeArray scratch 10
                liftIO $ (((readArray scratch 10) >>= \arg_0 -> (((pure (17 :: Int)) >>= \arg_0 -> (((readArray scratch 8) >>= readArray data_budget)) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= writeArray scratch 11
                liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (-) (((readArray scratch 8) >>= readArray data_budget)) (readArray scratch 11)) >>= uncurry (writeArray data_budget)
                liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (-) (((readArray scratch 7) >>= readArray data_temperature)) (readArray scratch 11)) >>= uncurry (writeArray data_temperature)
                liftIO $ liftA2 (,) (readArray scratch 7) (fmap (+ (1)) (((readArray scratch 7) >>= readArray data_age))) >>= uncurry (writeArray data_age)
                ifIO (((liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 7) >>= readArray data_temperature)) (pure (30 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 7) >>= readArray data_age)) (pure (4 :: Int)))))) (do
                  liftIO $ (((liftA2 (+) (pure (1 :: Int)) (liftA2 quot (liftA2 (-) (((readArray scratch 7) >>= readArray data_temperature)) (pure (28 :: Int))) (pure (2 :: Int)))) >>= \arg_0 -> (((readArray scratch 7) >>= readArray data_quantity)) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= writeArray scratch 12
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (-) (((readArray scratch 7) >>= readArray data_quantity)) (readArray scratch 12)) >>= uncurry (writeArray data_quantity)
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (((readArray scratch 7) >>= readArray data_spoiled)) (readArray scratch 12)) >>= uncurry (writeArray data_spoiled)
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (liftA2 (+) (readArray scratch 8) (((readArray scratch 7) >>= readArray data_age))) (pure (7 :: Int))) (pure (0 :: Int))) (do
                  liftIO $ (((liftA2 rem (liftA2 (+) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 4)) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 8))) (pure (29 :: Int))) >>= \arg_0 -> (((readArray scratch 7) >>= readArray data_quantity)) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= writeArray scratch 13
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (-) (((readArray scratch 7) >>= readArray data_quantity)) (readArray scratch 13)) >>= uncurry (writeArray data_quantity)
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (((readArray scratch 7) >>= readArray data_shipped)) (readArray scratch 13)) >>= uncurry (writeArray data_shipped)
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 7) >>= readArray data_quantity)) (pure (12 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (pure (30 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 8)) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 4))) (pure (65 :: Int)))) >>= uncurry (writeArray data_quantity)
                  liftIO $ liftA2 (,) (readArray scratch 7) (pure (0 :: Int)) >>= uncurry (writeArray data_age)
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (((readArray scratch 7) >>= readArray data_temperature)) (liftA2 (*) (pure (3 :: Int)) (((readArray scratch 7) >>= readArray data_quantity)))) (liftA2 (*) (pure (7 :: Int)) (((readArray scratch 7) >>= readArray data_spoiled)))) (liftA2 (*) (pure (13 :: Int)) (((readArray scratch 7) >>= readArray data_shipped)))) (readArray scratch 11)) >>= writeArray scratch 14
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 6)) (readArray scratch 14)) (pure (16777213 :: Int))) >>= writeArray scratch 6
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 15) (pure (24 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 15)) >>= writeArray scratch 15
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 6)) (((readArray scratch 15) >>= readArray data_budget))) (pure (16777213 :: Int))) >>= writeArray scratch 6
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 3)) (readArray scratch 6)) (pure (16777213 :: Int))) >>= writeArray scratch 3
            pure ())
        liftIO (readArray scratch 3) >>= throwE . Returned
        pure ()
  fn_benchmark
