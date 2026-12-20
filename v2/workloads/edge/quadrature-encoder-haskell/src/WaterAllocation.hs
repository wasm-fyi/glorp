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
  data_readings <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 12) 0 :: IO (IOUArray Int Int)
  let fn_gray arg_index = answer $ do
        liftIO (writeArray scratch 0 arg_index)
        liftIO $ (liftA2 rem (readArray scratch 0) (pure (4 :: Int))) >>= writeArray scratch 1
        liftIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (2 :: Int))) >>= \test -> if test /= 0 then (readArray scratch 1) else (liftA2 (-) (pure (5 :: Int)) (readArray scratch 1)))) >>= throwE . Returned
        pure ()
      fn_phase arg_state = answer $ do
        liftIO (writeArray scratch 2 arg_state)
        liftIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (2 :: Int))) >>= \test -> if test /= 0 then (readArray scratch 2) else (liftA2 (-) (pure (5 :: Int)) (readArray scratch 2)))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (4096 :: Int)) >>= writeArray scratch 3
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (1536 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
            pure ()) (do
            ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (readArray scratch 4) (pure (93 :: Int))) (pure (49 :: Int))) (do
              liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
              pure ()) (do
              liftIO $ (fmap (+ (-1)) (readArray scratch 3)) >>= writeArray scratch 3
              pure ())
            liftIO $ (readArray scratch 3) >>= writeArray scratch 5
            ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 4) (pure (43 :: Int))) (pure (11 :: Int))) (do
              liftIO $ (liftA2 (-) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
              pure ()) (do
              ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 4) (pure (107 :: Int))) (pure (29 :: Int))) (do
                liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
                pure ()) (do
                pure ())
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 4) (((readArray scratch 5) >>= \arg_0 -> fn_gray arg_0)) >>= uncurry (writeArray data_readings)
            pure ())
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
        liftIO $ (pure (4096 :: Int)) >>= writeArray scratch 7
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 9
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (pure (1536 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
            pure ()) (do
            liftIO $ (((((readArray scratch 10) >>= readArray data_readings)) >>= \arg_0 -> fn_phase arg_0)) >>= writeArray scratch 11
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (-) (readArray scratch 11) (readArray scratch 6)) (pure (4 :: Int))) (pure (4 :: Int))) >>= writeArray scratch 12
            ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 12) (pure (1 :: Int))) (do
              liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
              pure ()) (do
              ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 12) (pure (3 :: Int))) (do
                liftIO $ (fmap (+ (-1)) (readArray scratch 7)) >>= writeArray scratch 7
                pure ()) (do
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 12) (pure (2 :: Int))) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                  pure ()) (do
                  pure ())
                pure ())
              pure ())
            ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 10) (pure (13 :: Int))) (pure (0 :: Int))) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 9) (pure (31 :: Int))) (readArray scratch 7)) (liftA2 (*) (readArray scratch 8) (pure (3 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 9
              pure ()) (do
              pure ())
            liftIO $ (readArray scratch 11) >>= writeArray scratch 6
            pure ())
        liftIO (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 9) (pure (31 :: Int))) (readArray scratch 7)) (liftA2 (*) (readArray scratch 8) (pure (7 :: Int)))) (pure (16777213 :: Int))) >>= throwE . Returned
        pure ()
  fn_benchmark
