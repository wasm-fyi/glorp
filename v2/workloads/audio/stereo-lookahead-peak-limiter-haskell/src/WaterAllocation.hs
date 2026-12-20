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
  data_left <- newArray (0, 1687) 0 :: IO (IOUArray Int Int)
  data_right <- newArray (0, 1687) 0 :: IO (IOUArray Int Int)
  data_maximum <- newArray (0, 1687) 0 :: IO (IOUArray Int Int)
  data_queue <- newArray (0, 1687) 0 :: IO (IOUArray Int Int)
  data_gains <- newArray (0, 1663) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  let fn_magnitude arg_value = answer $ do
        liftIO (writeArray scratch 0 arg_value)
        liftIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (pure (0 :: Int))) >>= \test -> if test /= 0 then (fmap negate (readArray scratch 0)) else (readArray scratch 0))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 1
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (31 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (1688 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ (liftA2 (*) (pure (29 :: Int)) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 3)) (liftA2 (*) (pure (61 :: Int)) (liftA2 quot (readArray scratch 3) (pure (43 :: Int))))) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int)))) (pure (1103 :: Int))) (pure (551 :: Int)))) >>= writeArray scratch 4
                liftIO $ (liftA2 (*) (pure (23 :: Int)) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 3)) (liftA2 (*) (readArray scratch 2) (pure (19 :: Int)))) (pure (419 :: Int))) (pure (209 :: Int)))) >>= writeArray scratch 5
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (readArray scratch 3) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 2))) (pure (97 :: Int))) (pure (3 :: Int))) >>= \test -> if test /= 0 then (pure (9130 :: Int)) else (pure (0 :: Int)))) >>= writeArray scratch 6
                liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (+) (liftA2 (+) (readArray scratch 4) (readArray scratch 5)) (readArray scratch 6)) >>= uncurry (writeArray data_left)
                liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (+) (liftA2 (-) (readArray scratch 4) (readArray scratch 5)) (liftA2 quot (readArray scratch 6) (pure (2 :: Int)))) >>= uncurry (writeArray data_right)
                liftIO $ liftA2 (,) (readArray scratch 3) (((liftA2 (\a b -> fromEnum ((>) a b)) (((((readArray scratch 3) >>= readArray data_left)) >>= \arg_0 -> fn_magnitude arg_0)) (((((readArray scratch 3) >>= readArray data_right)) >>= \arg_0 -> fn_magnitude arg_0))) >>= \test -> if test /= 0 then (((((readArray scratch 3) >>= readArray data_left)) >>= \arg_0 -> fn_magnitude arg_0)) else (((((readArray scratch 3) >>= readArray data_right)) >>= \arg_0 -> fn_magnitude arg_0)))) >>= uncurry (writeArray data_maximum)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
            liftIO $ (pure (4096 :: Int)) >>= writeArray scratch 9
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (pure (1687 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
                pure ()) (do
                whileIO (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 8) (readArray scratch 7)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<=) a b)) (((((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray data_queue)) >>= readArray data_maximum)) (((readArray scratch 10) >>= readArray data_maximum)))))) (pure ()) $ do
                  liftIO $ (fmap (+ (-1)) (readArray scratch 8)) >>= writeArray scratch 8
                  pure ()
                liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 10) >>= uncurry (writeArray data_queue)
                liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 7) >>= readArray data_queue)) (liftA2 (-) (readArray scratch 10) (pure (23 :: Int)))) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 10) (pure (23 :: Int))) (do
                  liftIO $ (((((readArray scratch 7) >>= readArray data_queue)) >>= readArray data_maximum)) >>= writeArray scratch 11
                  liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 11) (pure (15800 :: Int))) >>= \test -> if test /= 0 then (liftA2 quot (pure (64716800 :: Int)) (readArray scratch 11)) else (pure (4096 :: Int)))) >>= writeArray scratch 12
                  ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (readArray scratch 9)) (do
                    liftIO $ (readArray scratch 12) >>= writeArray scratch 9
                    pure ()) (do
                    liftIO $ (liftA2 (+) (readArray scratch 9) (liftA2 quot (liftA2 (+) (liftA2 (-) (readArray scratch 12) (readArray scratch 9)) (pure (21 :: Int))) (pure (22 :: Int)))) >>= writeArray scratch 9
                    pure ())
                  liftIO $ liftA2 (,) (liftA2 (-) (readArray scratch 10) (pure (23 :: Int))) (readArray scratch 9) >>= uncurry (writeArray data_gains)
                  pure ()) (do
                  pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (pure (1664 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
                pure ()) (do
                liftIO $ (liftA2 quot (liftA2 (*) (((readArray scratch 13) >>= readArray data_left)) (((readArray scratch 13) >>= readArray data_gains))) (pure (4096 :: Int))) >>= writeArray scratch 14
                liftIO $ (liftA2 quot (liftA2 (*) (((readArray scratch 13) >>= readArray data_right)) (((readArray scratch 13) >>= readArray data_gains))) (pure (4096 :: Int))) >>= writeArray scratch 15
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 1)) (readArray scratch 14)) (liftA2 (*) (pure (3 :: Int)) (readArray scratch 15))) (((readArray scratch 13) >>= readArray data_gains))) (pure (64000 :: Int))) (pure (16777213 :: Int))) >>= writeArray scratch 1
                pure ())
            pure ())
        liftIO (readArray scratch 1) >>= throwE . Returned
        pure ()
  fn_benchmark
