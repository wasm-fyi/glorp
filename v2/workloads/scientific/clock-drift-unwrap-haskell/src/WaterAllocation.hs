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
  data_phase <- newArray (0, 8) 0 :: IO (IOUArray Int Int)
  data_times <- newArray (0, 8) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 13) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (9 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 1) (liftA2 (+) (pure (4030 :: Int)) (liftA2 (*) (pure (4 :: Int)) (readArray scratch 1))) >>= uncurry (writeArray data_phase)
            liftIO $ liftA2 (,) (readArray scratch 1) (pure (0 :: Int)) >>= uncurry (writeArray data_times)
            pure ())
        do
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (733 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            liftIO $ (liftA2 (*) (readArray scratch 2) (pure (83 :: Int))) >>= writeArray scratch 3
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (9 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (3 :: Int)))) (pure (29 :: Int))) (pure (4 :: Int))) (do
                  throwE ContinueFlow
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (liftA2 (+) (pure (4030 :: Int)) (liftA2 (*) (readArray scratch 4) (pure (4 :: Int)))) (liftA2 quot (liftA2 (*) (readArray scratch 3) (liftA2 (+) (pure (997 :: Int)) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 4)))) (pure (1000 :: Int)))) >>= writeArray scratch 5
                liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (7 :: Int)))) (pure (9 :: Int))) (pure (4 :: Int))) >>= writeArray scratch 6
                liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 5) (readArray scratch 6)) (pure (4096 :: Int))) >>= writeArray scratch 7
                liftIO $ (((readArray scratch 4) >>= readArray data_phase)) >>= writeArray scratch 8
                liftIO $ (liftA2 (-) (readArray scratch 3) (((readArray scratch 4) >>= readArray data_times))) >>= writeArray scratch 9
                liftIO $ (liftA2 (+) (readArray scratch 8) (readArray scratch 9)) >>= writeArray scratch 10
                liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (-) (readArray scratch 7) (liftA2 rem (readArray scratch 10) (pure (4096 :: Int)))) (pure (6144 :: Int))) (pure (4096 :: Int))) (pure (2048 :: Int))) >>= writeArray scratch 11
                liftIO $ (liftA2 (+) (readArray scratch 10) (readArray scratch 11)) >>= writeArray scratch 12
                liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 12) >>= uncurry (writeArray data_phase)
                liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 3) >>= uncurry (writeArray data_times)
                liftIO $ (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (-) (readArray scratch 12) (readArray scratch 8)) (pure (17 :: Int))) (liftA2 (*) (pure (37 :: Int)) (readArray scratch 11))) (pure (911 :: Int))) >>= writeArray scratch 13
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 13)) (readArray scratch 4)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
