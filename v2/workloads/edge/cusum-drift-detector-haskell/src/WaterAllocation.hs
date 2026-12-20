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
  data_scan <- newArray (0, 9499) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (31 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ (liftA2 (+) (pure (230 :: Int)) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 1))) >>= writeArray scratch 2
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (9500 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 quot (readArray scratch 3) (pure (313 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (11 :: Int))) >>= writeArray scratch 4
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (4 :: Int))) >>= \test -> if test /= 0 then (liftA2 (+) (pure (12 :: Int)) (liftA2 rem (readArray scratch 1) (pure (7 :: Int)))) else (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (7 :: Int))) >>= \test -> if test /= 0 then (fmap negate (liftA2 (+) (pure (11 :: Int)) (liftA2 rem (readArray scratch 1) (pure (7 :: Int))))) else (pure (0 :: Int)))))) >>= writeArray scratch 5
                liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (-) (liftA2 (+) (liftA2 (+) (readArray scratch 2) (readArray scratch 5)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (43 :: Int))) (pure (13 :: Int)))) (pure (23 :: Int)))) (pure (11 :: Int))) >>= uncurry (writeArray data_scan)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            liftIO $ (fmap negate (pure (40 :: Int))) >>= writeArray scratch 8
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (pure (9500 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                pure ()) (do
                liftIO $ (liftA2 (-) (((readArray scratch 9) >>= readArray data_scan)) (readArray scratch 2)) >>= writeArray scratch 10
                liftIO $ (liftA2 (+) (readArray scratch 6) (liftA2 (-) (readArray scratch 10) (pure (4 :: Int)))) >>= writeArray scratch 6
                liftIO $ (liftA2 (-) (readArray scratch 7) (liftA2 (+) (readArray scratch 10) (pure (4 :: Int)))) >>= writeArray scratch 7
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (0 :: Int))) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (0 :: Int))) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                  pure ()) (do
                  pure ())
                ifIO (((liftA2 (\a b -> fromEnum ((>=) a b)) (liftA2 (-) (readArray scratch 9) (readArray scratch 8)) (pure (35 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (((liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 6) (pure (84 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 7) (pure (84 :: Int))))))))) (do
                  liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 6) (readArray scratch 7)) >>= \test -> if test /= 0 then (pure (1 :: Int)) else (pure (2 :: Int)))) >>= writeArray scratch 11
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 9) (pure (3 :: Int)))) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 11))) (liftA2 rem (liftA2 (+) (readArray scratch 6) (readArray scratch 7)) (pure (17 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                  liftIO $ (readArray scratch 9) >>= writeArray scratch 8
                  pure ()) (do
                  pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
