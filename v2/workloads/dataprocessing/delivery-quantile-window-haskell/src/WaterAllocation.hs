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
  data_buckets <- newArray (0, 256) 0 :: IO (IOUArray Int Int)
  data_recent <- newArray (0, 90) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  let fn_index_change arg_value arg_delta = answer $ do
        liftIO (writeArray scratch 0 arg_value)
        liftIO (writeArray scratch 1 arg_delta)
        liftIO $ (liftA2 (+) (readArray scratch 0) (pure (1 :: Int))) >>= writeArray scratch 2
        whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (257 :: Int))) (pure ()) $ do
          liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray data_buckets)) (readArray scratch 1)) >>= uncurry (writeArray data_buckets)
          liftIO $ (liftA2 (+) (readArray scratch 2) (liftA2 (.&.) (readArray scratch 2) (fmap negate (readArray scratch 2)))) >>= writeArray scratch 2
          pure ()
        pure ()
      fn_select_rank arg_target = answer $ do
        liftIO (writeArray scratch 3 arg_target)
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
        liftIO $ (pure (128 :: Int)) >>= writeArray scratch 6
        whileIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 6) (pure (0 :: Int))) (pure ()) $ do
          liftIO $ (liftA2 (+) (readArray scratch 5) (readArray scratch 6)) >>= writeArray scratch 7
          ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (257 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (+) (readArray scratch 4) (((readArray scratch 7) >>= readArray data_buckets))) (readArray scratch 3))))) (do
            liftIO $ (readArray scratch 7) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (readArray scratch 4) (((readArray scratch 7) >>= readArray data_buckets))) >>= writeArray scratch 4
            pure ()) (do
            pure ())
          liftIO $ (liftA2 quot (readArray scratch 6) (pure (2 :: Int))) >>= writeArray scratch 6
          pure ()
        liftIO (readArray scratch 5) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 8
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (pure (31 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (pure (257 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 10) (pure (0 :: Int)) >>= uncurry (writeArray data_buckets)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (pure (2700 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                pure ()) (do
                liftIO $ (liftA2 rem (readArray scratch 11) (pure (91 :: Int))) >>= writeArray scratch 12
                ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 11) (pure (91 :: Int))) (do
                  void . liftIO $ ((((readArray scratch 12) >>= readArray data_recent)) >>= \arg_0 -> (fmap negate (pure (1 :: Int))) >>= \arg_1 -> fn_index_change arg_0 arg_1)
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 9) (pure (7 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 11) (pure (19 :: Int))) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 11) (pure (31 :: Int)))) (pure (83 :: Int))) (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (readArray scratch 11) (pure (37 :: Int))) (pure (9 :: Int))) >>= \test -> if test /= 0 then (pure (87 :: Int)) else (pure (0 :: Int))))) >>= writeArray scratch 13
                liftIO $ liftA2 (,) (readArray scratch 12) (readArray scratch 13) >>= uncurry (writeArray data_recent)
                void . liftIO $ ((readArray scratch 13) >>= \arg_0 -> (pure (1 :: Int)) >>= \arg_1 -> fn_index_change arg_0 arg_1)
                ifIO (((liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 11) (liftA2 (-) (pure (91 :: Int)) (pure (1 :: Int)))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 11) (pure (11 :: Int))) (pure (0 :: Int)))))) (do
                  liftIO $ (((pure (82 :: Int)) >>= \arg_0 -> fn_select_rank arg_0)) >>= writeArray scratch 14
                  liftIO $ (((pure (46 :: Int)) >>= \arg_0 -> fn_select_rank arg_0)) >>= writeArray scratch 15
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (31 :: Int))) (liftA2 (*) (pure (19 :: Int)) (readArray scratch 14))) (liftA2 (*) (pure (3 :: Int)) (readArray scratch 15))) (pure (16777213 :: Int))) >>= writeArray scratch 8
                  pure ()) (do
                  pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 8) >>= throwE . Returned
        pure ()
  fn_benchmark
