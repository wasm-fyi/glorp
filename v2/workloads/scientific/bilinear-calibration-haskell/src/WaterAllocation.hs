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
  data_correction <- newArray (0, 87) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (28 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (8 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (11 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                    pure ()) (do
                    liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (11 :: Int))) (readArray scratch 3)) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (17 :: Int))) (liftA2 (*) (liftA2 (*) (readArray scratch 3) (readArray scratch 3)) (pure (9 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (255 :: Int))) (pure (91 :: Int))) >>= uncurry (writeArray data_correction)
                    pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (3900 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (137 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (21 :: Int))) (pure (17 :: Int)))) (pure (640 :: Int))) >>= writeArray scratch 5
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (23 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (17 :: Int))) (pure (3 :: Int)))) (pure (448 :: Int))) >>= writeArray scratch 6
                liftIO $ (liftA2 quot (readArray scratch 5) (pure (64 :: Int))) >>= writeArray scratch 7
                liftIO $ (liftA2 quot (readArray scratch 6) (pure (64 :: Int))) >>= writeArray scratch 8
                liftIO $ (liftA2 rem (readArray scratch 5) (pure (64 :: Int))) >>= writeArray scratch 9
                liftIO $ (liftA2 rem (readArray scratch 6) (pure (64 :: Int))) >>= writeArray scratch 10
                liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (11 :: Int))) (readArray scratch 7)) >>= writeArray scratch 11
                liftIO $ (liftA2 (+) (liftA2 (*) (((readArray scratch 11) >>= readArray data_correction)) (liftA2 (-) (pure (64 :: Int)) (readArray scratch 9))) (liftA2 (*) (((liftA2 (+) (readArray scratch 11) (pure (1 :: Int))) >>= readArray data_correction)) (readArray scratch 9))) >>= writeArray scratch 12
                liftIO $ (liftA2 (+) (liftA2 (*) (((liftA2 (+) (readArray scratch 11) (pure (11 :: Int))) >>= readArray data_correction)) (liftA2 (-) (pure (64 :: Int)) (readArray scratch 9))) (liftA2 (*) (((liftA2 (+) (readArray scratch 11) (pure (12 :: Int))) >>= readArray data_correction)) (readArray scratch 9))) >>= writeArray scratch 13
                liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (readArray scratch 12) (liftA2 (-) (pure (64 :: Int)) (readArray scratch 10))) (liftA2 (*) (readArray scratch 13) (readArray scratch 10))) (pure (4096 :: Int))) >>= writeArray scratch 14
                liftIO $ (liftA2 (+) (liftA2 quot (liftA2 (*) (readArray scratch 5) (pure (21 :: Int))) (pure (64 :: Int))) (pure (47 :: Int))) >>= writeArray scratch 15
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 15)) (readArray scratch 14)) (pure (111 :: Int))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
