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
  data_stock <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  data_pipeline <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_estimate <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  data_pending <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 17) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (53 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (384 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_pipeline)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (32 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (+) (pure (51 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (63 :: Int)))) >>= uncurry (writeArray data_stock)
                liftIO $ liftA2 (,) (readArray scratch 3) (pure (96 :: Int)) >>= uncurry (writeArray data_estimate)
                liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_pending)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (138 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (32 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                    pure ()) (do
                    liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (12 :: Int))) (liftA2 rem (readArray scratch 4) (pure (12 :: Int)))) >>= writeArray scratch 6
                    liftIO $ (((readArray scratch 6) >>= readArray data_pipeline)) >>= writeArray scratch 7
                    liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (((readArray scratch 5) >>= readArray data_stock)) (readArray scratch 7)) >>= uncurry (writeArray data_stock)
                    liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (-) (((readArray scratch 5) >>= readArray data_pending)) (readArray scratch 7)) >>= uncurry (writeArray data_pending)
                    liftIO $ liftA2 (,) (readArray scratch 6) (pure (0 :: Int)) >>= uncurry (writeArray data_pipeline)
                    liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (liftA2 (+) (readArray scratch 4) (liftA2 (*) (readArray scratch 5) (pure (3 :: Int)))) (readArray scratch 1)) (pure (37 :: Int))) (pure (4 :: Int))) >>= \test -> if test /= 0 then (pure (15 :: Int)) else (pure (0 :: Int)))) >>= writeArray scratch 8
                    liftIO $ (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (11 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (19 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (13 :: Int))) (pure (17 :: Int)))) (pure (21 :: Int))) (readArray scratch 8)) >>= writeArray scratch 9
                    liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 5) >>= readArray data_stock)) (readArray scratch 9)) >>= \test -> if test /= 0 then (((readArray scratch 5) >>= readArray data_stock)) else (readArray scratch 9))) >>= writeArray scratch 10
                    liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (-) (((readArray scratch 5) >>= readArray data_stock)) (readArray scratch 10)) >>= uncurry (writeArray data_stock)
                    liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 quot (liftA2 (+) (liftA2 (*) (pure (7 :: Int)) (((readArray scratch 5) >>= readArray data_estimate))) (liftA2 (*) (readArray scratch 9) (pure (8 :: Int)))) (pure (8 :: Int))) >>= uncurry (writeArray data_estimate)
                    liftIO $ (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 quot (readArray scratch 4) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (3 :: Int)))) (readArray scratch 1)) (pure (9 :: Int)))) >>= writeArray scratch 11
                    liftIO $ (liftA2 (+) (pure (10 :: Int)) (liftA2 rem (readArray scratch 5) (pure (11 :: Int)))) >>= writeArray scratch 12
                    liftIO $ (liftA2 (+) (liftA2 quot (liftA2 (*) (((readArray scratch 5) >>= readArray data_estimate)) (liftA2 (+) (readArray scratch 11) (pure (2 :: Int)))) (pure (8 :: Int))) (readArray scratch 12)) >>= writeArray scratch 13
                    liftIO $ (liftA2 (+) (((readArray scratch 5) >>= readArray data_stock)) (((readArray scratch 5) >>= readArray data_pending))) >>= writeArray scratch 14
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (readArray scratch 13)) (do
                      liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (-) (readArray scratch 13) (readArray scratch 14)) (pure (7 :: Int))) (pure (8 :: Int))) >>= writeArray scratch 15
                      liftIO $ (liftA2 (*) (readArray scratch 15) (pure (8 :: Int))) >>= writeArray scratch 16
                      liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (12 :: Int))) (liftA2 rem (liftA2 (+) (readArray scratch 4) (readArray scratch 11)) (pure (12 :: Int)))) >>= writeArray scratch 17
                      liftIO $ liftA2 (,) (readArray scratch 17) (liftA2 (+) (((readArray scratch 17) >>= readArray data_pipeline)) (readArray scratch 16)) >>= uncurry (writeArray data_pipeline)
                      liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (((readArray scratch 5) >>= readArray data_pending)) (readArray scratch 16)) >>= uncurry (writeArray data_pending)
                      liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 16))) (readArray scratch 4)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                      pure ()) (do
                      pure ())
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (17 :: Int)) (liftA2 (-) (readArray scratch 9) (readArray scratch 10)))) (((readArray scratch 5) >>= readArray data_stock))) (readArray scratch 5)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
