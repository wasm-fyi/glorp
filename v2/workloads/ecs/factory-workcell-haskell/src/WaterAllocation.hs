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
  data_heat <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  data_remaining <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  data_defects <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  data_completed <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  data_queued <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 12) 0 :: IO (IOUArray Int Int)
  let fn_lesser arg_first arg_second = answer $ do
        liftIO (writeArray scratch 0 arg_first)
        liftIO (writeArray scratch 1 arg_second)
        liftIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (readArray scratch 1)) >>= \test -> if test /= 0 then (readArray scratch 0) else (readArray scratch 1))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (64 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_queued)
            pure ())
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (1024 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (readArray scratch 3) (pure (31 :: Int))) >>= uncurry (writeArray data_heat)
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (readArray scratch 3) (pure (53 :: Int))) >>= uncurry (writeArray data_remaining)
            liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_completed)
            liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_defects)
            pure ())
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 4
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (72 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (64 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 6) (liftA2 (+) (((readArray scratch 6) >>= readArray data_queued)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 6)) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 5))) (pure (109 :: Int)))) >>= uncurry (writeArray data_queued)
                pure ())
            liftIO $ (pure (17 :: Int)) >>= writeArray scratch 7
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (1024 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                pure ()) (do
                liftIO $ (liftA2 rem (readArray scratch 8) (pure (64 :: Int))) >>= writeArray scratch 9
                ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (((readArray scratch 8) >>= readArray data_heat)) (pure (90 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (-) (((readArray scratch 8) >>= readArray data_heat)) (pure (18 :: Int))) >>= uncurry (writeArray data_heat)
                  pure ()) (do
                  ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 8) >>= readArray data_remaining)) (pure (0 :: Int))) (do
                    liftIO $ liftA2 (,) (readArray scratch 8) (((((readArray scratch 9) >>= readArray data_queued)) >>= \arg_0 -> (liftA2 (+) (pure (12 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 9)) (readArray scratch 5)) (pure (31 :: Int)))) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= uncurry (writeArray data_remaining)
                    liftIO $ liftA2 (,) (readArray scratch 9) (liftA2 (-) (((readArray scratch 9) >>= readArray data_queued)) (((readArray scratch 8) >>= readArray data_remaining))) >>= uncurry (writeArray data_queued)
                    pure ()) (do
                    pure ())
                  liftIO $ (((((readArray scratch 8) >>= readArray data_remaining)) >>= \arg_0 -> (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (*) (pure (7 :: Int)) (readArray scratch 8)) (pure (13 :: Int)))) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= writeArray scratch 10
                  liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (-) (((readArray scratch 8) >>= readArray data_remaining)) (readArray scratch 10)) >>= uncurry (writeArray data_remaining)
                  ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 10) (pure (0 :: Int))) (do
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (((readArray scratch 8) >>= readArray data_heat)) (liftA2 (+) (readArray scratch 10) (pure (2 :: Int)))) >>= uncurry (writeArray data_heat)
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (3 :: Int)) (((readArray scratch 8) >>= readArray data_heat))) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 5))) (readArray scratch 9)) (liftA2 (+) (readArray scratch 10) (pure (1 :: Int)))) >>= writeArray scratch 11
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 8) >>= readArray data_heat)) (pure (50 :: Int))) (do
                      liftIO $ (liftA2 quot (readArray scratch 11) (pure (4 :: Int))) >>= writeArray scratch 11
                      pure ()) (do
                      pure ())
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (((readArray scratch 8) >>= readArray data_defects)) (readArray scratch 11)) >>= uncurry (writeArray data_defects)
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (((readArray scratch 8) >>= readArray data_completed)) (liftA2 (-) (readArray scratch 10) (readArray scratch 11))) >>= uncurry (writeArray data_completed)
                    liftIO $ liftA2 (,) (liftA2 rem (liftA2 (+) (readArray scratch 9) (pure (17 :: Int))) (pure (64 :: Int))) (liftA2 (+) (((liftA2 rem (liftA2 (+) (readArray scratch 9) (pure (17 :: Int))) (pure (64 :: Int))) >>= readArray data_queued)) (readArray scratch 11)) >>= uncurry (writeArray data_queued)
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 quot (((readArray scratch 8) >>= readArray data_heat)) (pure (2 :: Int))) >>= uncurry (writeArray data_heat)
                    pure ())
                  pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 7)) (((readArray scratch 8) >>= readArray data_remaining))) (liftA2 (*) (pure (3 :: Int)) (((readArray scratch 8) >>= readArray data_completed)))) (liftA2 (*) (pure (11 :: Int)) (((readArray scratch 8) >>= readArray data_defects)))) (liftA2 (*) (pure (7 :: Int)) (((readArray scratch 8) >>= readArray data_heat)))) (pure (16777213 :: Int))) >>= writeArray scratch 7
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (64 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 7)) (((readArray scratch 12) >>= readArray data_queued))) (pure (16777213 :: Int))) >>= writeArray scratch 7
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 4)) (readArray scratch 7)) (pure (16777213 :: Int))) >>= writeArray scratch 4
            pure ())
        liftIO (readArray scratch 4) >>= throwE . Returned
        pure ()
  fn_benchmark
