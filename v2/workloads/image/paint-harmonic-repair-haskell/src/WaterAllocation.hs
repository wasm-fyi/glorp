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
  data_current <- newArray (0, 1279) 0 :: IO (IOUArray Int Int)
  data_source <- newArray (0, 1279) 0 :: IO (IOUArray Int Int)
  data_missing <- newArray (0, 1279) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (27 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (1280 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ (liftA2 rem (readArray scratch 2) (pure (40 :: Int))) >>= writeArray scratch 3
                liftIO $ (liftA2 quot (readArray scratch 2) (pure (40 :: Int))) >>= writeArray scratch 4
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 3) (readArray scratch 4))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (256 :: Int))) >>= writeArray scratch 5
                liftIO $ (liftA2 (+) (pure (10 :: Int)) (liftA2 rem (liftA2 (*) (readArray scratch 1) (pure (3 :: Int))) (pure (22 :: Int)))) >>= writeArray scratch 6
                liftIO $ (liftA2 (+) (pure (6 :: Int)) (liftA2 rem (liftA2 (*) (readArray scratch 1) (pure (5 :: Int))) (pure (20 :: Int)))) >>= writeArray scratch 7
                liftIO $ (liftA2 (-) (readArray scratch 3) (readArray scratch 6)) >>= writeArray scratch 8
                liftIO $ (liftA2 (-) (readArray scratch 4) (readArray scratch 7)) >>= writeArray scratch 9
                liftIO $ (((((((((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 3) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (39 :: Int)))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 4) (pure (0 :: Int)))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (31 :: Int)))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (+) (liftA2 (*) (liftA2 (*) (readArray scratch 8) (readArray scratch 8)) (pure (2 :: Int))) (liftA2 (*) (readArray scratch 9) (readArray scratch 9))) (pure (40 :: Int)))))) >>= writeArray scratch 10
                liftIO $ liftA2 (,) (readArray scratch 2) (((readArray scratch 10) >>= \test -> if test /= 0 then (pure (1 :: Int)) else (pure (0 :: Int)))) >>= uncurry (writeArray data_missing)
                liftIO $ liftA2 (,) (readArray scratch 2) (((readArray scratch 10) >>= \test -> if test /= 0 then (pure (128 :: Int)) else (readArray scratch 5))) >>= uncurry (writeArray data_source)
                liftIO $ liftA2 (,) (readArray scratch 2) (((readArray scratch 2) >>= readArray data_source)) >>= uncurry (writeArray data_current)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (pure (28 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                pure ()) (do
                do
                  liftIO $ (pure (41 :: Int)) >>= writeArray scratch 12
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (1239 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                    pure ()) (do
                    ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 12) >>= readArray data_missing)) (pure (1 :: Int))) (do
                      liftIO $ liftA2 (,) (readArray scratch 12) (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (((liftA2 (-) (readArray scratch 12) (pure (1 :: Int))) >>= readArray data_source)) (((liftA2 (+) (readArray scratch 12) (pure (1 :: Int))) >>= readArray data_source))) (((liftA2 (-) (readArray scratch 12) (pure (40 :: Int))) >>= readArray data_source))) (((liftA2 (+) (readArray scratch 12) (pure (40 :: Int))) >>= readArray data_source))) (pure (2 :: Int))) (pure (4 :: Int))) >>= uncurry (writeArray data_current)
                      pure ()) (do
                      pure ())
                    pure ())
                do
                  liftIO $ (pure (41 :: Int)) >>= writeArray scratch 13
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (pure (1239 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
                    pure ()) (do
                    ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 13) >>= readArray data_missing)) (pure (1 :: Int))) (do
                      liftIO $ liftA2 (,) (readArray scratch 13) (((readArray scratch 13) >>= readArray data_current)) >>= uncurry (writeArray data_source)
                      pure ()) (do
                      pure ())
                    pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (pure (1280 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                pure ()) (do
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 14) >>= readArray data_missing)) (pure (1 :: Int))) (do
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 14) (pure (3 :: Int)))) (((readArray scratch 14) >>= readArray data_current))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                  pure ()) (do
                  pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
