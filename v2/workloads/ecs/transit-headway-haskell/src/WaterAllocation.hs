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
  data_waiting <- newArray (0, 287) 0 :: IO (IOUArray Int Int)
  data_release <- newArray (0, 287) 0 :: IO (IOUArray Int Int)
  data_stop <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_travel <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_riders <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_revenue <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  let fn_lesser arg_first arg_second = answer $ do
        liftIO (writeArray scratch 0 arg_first)
        liftIO (writeArray scratch 1 arg_second)
        liftIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (readArray scratch 1)) >>= \test -> if test /= 0 then (readArray scratch 0) else (readArray scratch 1))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (288 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_waiting)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_release)
            pure ())
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (384 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 quot (readArray scratch 3) (pure (12 :: Int))) (pure (24 :: Int))) >>= uncurry (writeArray data_stop)
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (*) (pure (7 :: Int)) (readArray scratch 3)) (pure (19 :: Int))) >>= uncurry (writeArray data_travel)
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (readArray scratch 3) (pure (43 :: Int))) >>= uncurry (writeArray data_riders)
            liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_revenue)
            pure ())
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 4
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (72 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
            pure ()) (do
            liftIO $ (pure (17 :: Int)) >>= writeArray scratch 6
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (288 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (((readArray scratch 7) >>= readArray data_waiting)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 7)) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 5))) (liftA2 (*) (pure (13 :: Int)) (liftA2 quot (readArray scratch 5) (pure (7 :: Int))))) (pure (19 :: Int)))) >>= uncurry (writeArray data_waiting)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (384 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                pure ()) (do
                liftIO $ (liftA2 rem (readArray scratch 8) (pure (12 :: Int))) >>= writeArray scratch 9
                liftIO $ (liftA2 (+) (liftA2 (*) (pure (24 :: Int)) (readArray scratch 9)) (((readArray scratch 8) >>= readArray data_stop))) >>= writeArray scratch 10
                liftIO $ (liftA2 (+) (pure (43 :: Int)) (liftA2 rem (readArray scratch 8) (pure (35 :: Int)))) >>= writeArray scratch 11
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 8) >>= readArray data_travel)) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 8) (fmap (+ (-1)) (((readArray scratch 8) >>= readArray data_travel))) >>= uncurry (writeArray data_travel)
                  pure ()) (do
                  ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 5) (((readArray scratch 10) >>= readArray data_release))) (do
                    liftIO $ (((((readArray scratch 8) >>= readArray data_riders)) >>= \arg_0 -> (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 5)) (liftA2 (*) (pure (17 :: Int)) (((readArray scratch 8) >>= readArray data_stop)))) (((readArray scratch 8) >>= readArray data_riders))) (pure (21 :: Int))) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= writeArray scratch 12
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (-) (((readArray scratch 8) >>= readArray data_riders)) (readArray scratch 12)) >>= uncurry (writeArray data_riders)
                    liftIO $ (((liftA2 (-) (readArray scratch 11) (((readArray scratch 8) >>= readArray data_riders))) >>= \arg_0 -> (((readArray scratch 10) >>= readArray data_waiting)) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= writeArray scratch 13
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (((readArray scratch 8) >>= readArray data_riders)) (readArray scratch 13)) >>= uncurry (writeArray data_riders)
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (((readArray scratch 8) >>= readArray data_revenue)) (liftA2 (*) (readArray scratch 13) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (readArray scratch 9) (pure (4 :: Int)))))) >>= uncurry (writeArray data_revenue)
                    liftIO $ liftA2 (,) (readArray scratch 10) (liftA2 (-) (((readArray scratch 10) >>= readArray data_waiting)) (readArray scratch 13)) >>= uncurry (writeArray data_waiting)
                    liftIO $ liftA2 (,) (readArray scratch 10) (liftA2 (+) (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) (liftA2 quot (readArray scratch 13) (pure (17 :: Int)))) >>= uncurry (writeArray data_release)
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (19 :: Int)) (readArray scratch 10)) (readArray scratch 9)) (pure (9 :: Int)))) (liftA2 quot (readArray scratch 13) (pure (12 :: Int)))) >>= uncurry (writeArray data_travel)
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 rem (liftA2 (+) (((readArray scratch 8) >>= readArray data_stop)) (pure (1 :: Int))) (pure (24 :: Int))) >>= uncurry (writeArray data_stop)
                    pure ()) (do
                    pure ())
                  pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 6)) (liftA2 (*) (pure (7 :: Int)) (((readArray scratch 8) >>= readArray data_riders)))) (((readArray scratch 8) >>= readArray data_revenue))) (liftA2 (*) (pure (13 :: Int)) (((readArray scratch 8) >>= readArray data_stop)))) (((readArray scratch 8) >>= readArray data_travel))) (pure (16777213 :: Int))) >>= writeArray scratch 6
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (pure (288 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 6)) (((readArray scratch 14) >>= readArray data_waiting))) (pure (16777213 :: Int))) >>= writeArray scratch 6
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 4)) (readArray scratch 6)) (pure (16777213 :: Int))) >>= writeArray scratch 4
            pure ())
        liftIO (readArray scratch 4) >>= throwE . Returned
        pure ()
  fn_benchmark
