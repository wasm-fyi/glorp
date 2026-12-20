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
  data_input <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  data_control <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (47 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (2048 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (51 :: Int))) (pure (5 :: Int)))) (pure (511 :: Int))) >>= writeArray scratch 3
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (*) (liftA2 (-) (readArray scratch 3) (pure (255 :: Int))) (pure (47 :: Int))) >>= uncurry (writeArray data_input)
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (51 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (37 :: Int))) (pure (29 :: Int)))) (pure (20001 :: Int))) >>= uncurry (writeArray data_control)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            liftIO $ (pure (4096 :: Int)) >>= writeArray scratch 5
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (2048 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                pure ()) (do
                liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 6) >>= readArray data_control)) (readArray scratch 4)) >>= \test -> if test /= 0 then (pure (5 :: Int)) else (pure (71 :: Int)))) >>= writeArray scratch 7
                liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (readArray scratch 4) (readArray scratch 7)) (liftA2 (*) (((readArray scratch 6) >>= readArray data_control)) (liftA2 (-) (pure (72 :: Int)) (readArray scratch 7)))) (pure (72 :: Int))) >>= writeArray scratch 4
                liftIO $ (liftA2 (+) (pure (2400 :: Int)) (liftA2 rem (liftA2 (*) (readArray scratch 1) (pure (71 :: Int))) (pure (2900 :: Int)))) >>= writeArray scratch 8
                liftIO $ (pure (4096 :: Int)) >>= writeArray scratch 9
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 4) (readArray scratch 8)) (do
                  liftIO $ (liftA2 quot (liftA2 (*) (liftA2 (+) (readArray scratch 8) (liftA2 quot (liftA2 (-) (readArray scratch 4) (readArray scratch 8)) (pure (4 :: Int)))) (pure (4096 :: Int))) (readArray scratch 4)) >>= writeArray scratch 9
                  pure ()) (do
                  pure ())
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (readArray scratch 5)) >>= \test -> if test /= 0 then (pure (2 :: Int)) else (pure (15 :: Int)))) >>= writeArray scratch 10
                liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (readArray scratch 5) (readArray scratch 10)) (liftA2 (*) (readArray scratch 9) (liftA2 (-) (pure (16 :: Int)) (readArray scratch 10)))) (pure (16 :: Int))) >>= writeArray scratch 5
                liftIO $ (liftA2 quot (liftA2 (*) (((readArray scratch 6) >>= readArray data_input)) (readArray scratch 5)) (pure (4096 :: Int))) >>= writeArray scratch 11
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 11)) (pure (16000 :: Int))) (liftA2 rem (readArray scratch 4) (pure (111 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
