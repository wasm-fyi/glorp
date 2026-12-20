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
  data_disparity <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  data_depth <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (49 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ (liftA2 rem (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 3
                liftIO $ (liftA2 quot (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 4
                liftIO $ (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (5 :: Int)))) (pure (19 :: Int))) (pure (2 :: Int))) >>= writeArray scratch 5
                liftIO $ liftA2 (,) (readArray scratch 2) (((readArray scratch 5) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (liftA2 (+) (pure (16 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (9 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (29 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (71 :: Int)))))) >>= uncurry (writeArray data_disparity)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (24 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (64 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                    pure ()) (do
                    liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (64 :: Int))) (readArray scratch 7)) >>= writeArray scratch 8
                    liftIO $ (((readArray scratch 8) >>= readArray data_disparity)) >>= writeArray scratch 9
                    ifIO (((((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 9) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 7) (pure (0 :: Int)))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (63 :: Int)))))) (do
                      liftIO $ (((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray data_disparity)) >>= writeArray scratch 10
                      liftIO $ (((liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= readArray data_disparity)) >>= writeArray scratch 11
                      ifIO (((((((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 10) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 11) (pure (0 :: Int)))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (-) (readArray scratch 10) (readArray scratch 11)) (pure (24 :: Int)))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (-) (readArray scratch 11) (readArray scratch 10)) (pure (24 :: Int)))))) (do
                        liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (+) (readArray scratch 10) (readArray scratch 11)) (pure (1 :: Int))) (pure (2 :: Int))) >>= writeArray scratch 9
                        pure ()) (do
                        pure ())
                      pure ()) (do
                      pure ())
                    ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 9) (pure (0 :: Int))) (do
                      liftIO $ liftA2 (,) (readArray scratch 8) (pure (0 :: Int)) >>= uncurry (writeArray data_depth)
                      pure ()) (do
                      liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 quot (liftA2 (+) (pure (92160 :: Int)) (liftA2 quot (readArray scratch 9) (pure (2 :: Int)))) (readArray scratch 9)) >>= uncurry (writeArray data_depth)
                      pure ())
                    pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                pure ()) (do
                ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((readArray scratch 12) >>= readArray data_depth)) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 quot (liftA2 (*) (liftA2 (-) (liftA2 rem (readArray scratch 12) (pure (64 :: Int))) (pure (32 :: Int))) (((readArray scratch 12) >>= readArray data_depth))) (pure (384 :: Int))) >>= writeArray scratch 13
                  liftIO $ (liftA2 (+) (liftA2 (+) (((readArray scratch 12) >>= readArray data_depth)) (readArray scratch 13)) (pure (1 :: Int))) >>= writeArray scratch 14
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 14)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                  pure ()) (do
                  pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
