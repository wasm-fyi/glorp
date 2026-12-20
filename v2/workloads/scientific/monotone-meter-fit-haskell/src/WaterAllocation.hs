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
  data_sums <- newArray (0, 39) 0 :: IO (IOUArray Int Int)
  data_weights <- newArray (0, 39) 0 :: IO (IOUArray Int Int)
  data_spans <- newArray (0, 39) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (57 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (40 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ (liftA2 (-) (liftA2 (+) (liftA2 (+) (pure (70 :: Int)) (liftA2 (*) (readArray scratch 3) (liftA2 (+) (pure (5 :: Int)) (liftA2 rem (readArray scratch 1) (pure (17 :: Int)))))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (37 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (47 :: Int)))) (pure (23 :: Int))) >>= writeArray scratch 4
                liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (12 :: Int)))) >>= writeArray scratch 5
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (*) (readArray scratch 4) (readArray scratch 5)) >>= uncurry (writeArray data_sums)
                liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 5) >>= uncurry (writeArray data_weights)
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (1 :: Int)) >>= uncurry (writeArray data_spans)
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                whileIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 2) (pure (1 :: Int))) (pure ()) $ do
                  liftIO $ (liftA2 (-) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 6
                  liftIO $ (liftA2 (-) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 7
                  ifIO (liftA2 (\a b -> fromEnum ((<=) a b)) (liftA2 (*) (((readArray scratch 7) >>= readArray data_sums)) (((readArray scratch 6) >>= readArray data_weights))) (liftA2 (*) (((readArray scratch 6) >>= readArray data_sums)) (((readArray scratch 7) >>= readArray data_weights)))) (do
                    throwE BreakFlow
                    pure ()) (do
                    pure ())
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (((readArray scratch 7) >>= readArray data_sums)) (((readArray scratch 6) >>= readArray data_sums))) >>= uncurry (writeArray data_sums)
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (((readArray scratch 7) >>= readArray data_weights)) (((readArray scratch 6) >>= readArray data_weights))) >>= uncurry (writeArray data_weights)
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (((readArray scratch 7) >>= readArray data_spans)) (((readArray scratch 6) >>= readArray data_spans))) >>= uncurry (writeArray data_spans)
                  liftIO $ (fmap (+ (-1)) (readArray scratch 2)) >>= writeArray scratch 2
                  pure ()
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (readArray scratch 2)) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                pure ()) (do
                liftIO $ (liftA2 quot (liftA2 (*) (((readArray scratch 9) >>= readArray data_sums)) (pure (128 :: Int))) (((readArray scratch 9) >>= readArray data_weights))) >>= writeArray scratch 10
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (((readArray scratch 9) >>= readArray data_spans))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                    pure ()) (do
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 10))) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 8))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                    liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
