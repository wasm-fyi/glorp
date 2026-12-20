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
  data_seen <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  data_high <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 0
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (pure (768 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 0)) >>= writeArray scratch 0
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 0) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray data_seen)
            pure ())
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (16 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 1) (liftA2 (+) (pure (65515 :: Int)) (readArray scratch 1)) >>= uncurry (writeArray data_high)
            pure ())
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 2
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (4832 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
            pure ()) (do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 quot (readArray scratch 3) (pure (21 :: Int)))) (pure (16 :: Int))) >>= writeArray scratch 4
            liftIO $ (liftA2 (+) (liftA2 (+) (pure (65500 :: Int)) (liftA2 quot (readArray scratch 3) (pure (5 :: Int)))) (readArray scratch 4)) >>= writeArray scratch 5
            ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (readArray scratch 3) (pure (11 :: Int))) (pure (3 :: Int))) (do
              liftIO $ (liftA2 (-) (readArray scratch 5) (liftA2 rem (liftA2 (*) (readArray scratch 3) (pure (9 :: Int))) (pure (55 :: Int)))) >>= writeArray scratch 5
              pure ()) (do
              pure ())
            liftIO $ (liftA2 rem (readArray scratch 5) (pure (65536 :: Int))) >>= writeArray scratch 6
            liftIO $ (((readArray scratch 4) >>= readArray data_high)) >>= writeArray scratch 7
            liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (-) (readArray scratch 6) (liftA2 rem (readArray scratch 7) (pure (65536 :: Int)))) (pure (98304 :: Int))) (pure (65536 :: Int))) (pure (32768 :: Int))) >>= writeArray scratch 8
            liftIO $ (liftA2 (+) (readArray scratch 7) (readArray scratch 8)) >>= writeArray scratch 9
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
            ifIO (liftA2 (\a b -> fromEnum ((<=) a b)) (readArray scratch 8) (fmap negate (pure (48 :: Int)))) (do
              liftIO $ (pure (3 :: Int)) >>= writeArray scratch 10
              pure ()) (do
              liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (48 :: Int))) (liftA2 rem (readArray scratch 9) (pure (48 :: Int)))) >>= writeArray scratch 11
              ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 11) >>= readArray data_seen)) (readArray scratch 9)) (do
                liftIO $ (pure (2 :: Int)) >>= writeArray scratch 10
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 11) (readArray scratch 9) >>= uncurry (writeArray data_seen)
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 9) (readArray scratch 7)) (do
                  liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 9) >>= uncurry (writeArray data_high)
                  pure ()) (do
                  pure ())
                pure ())
              pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (3 :: Int)))) (liftA2 (*) (readArray scratch 10) (pure (113 :: Int)))) (liftA2 rem (readArray scratch 6) (pure (149 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 2
            pure ())
        liftIO (readArray scratch 2) >>= throwE . Returned
        pure ()
  fn_benchmark
