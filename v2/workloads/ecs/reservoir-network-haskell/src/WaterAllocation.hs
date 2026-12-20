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
  data_stored <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  data_capacity <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  data_overflow <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  data_exported <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  data_receipts <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 10) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 0
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (pure (1536 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 0)) >>= writeArray scratch 0
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 (+) (pure (14 :: Int)) (liftA2 rem (liftA2 (*) (readArray scratch 0) (pure (11 :: Int))) (pure (95 :: Int)))) >>= uncurry (writeArray data_stored)
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 (+) (pure (130 :: Int)) (liftA2 rem (liftA2 (*) (readArray scratch 0) (pure (17 :: Int))) (pure (113 :: Int)))) >>= uncurry (writeArray data_capacity)
            liftIO $ liftA2 (,) (readArray scratch 0) (pure (0 :: Int)) >>= uncurry (writeArray data_overflow)
            liftIO $ liftA2 (,) (readArray scratch 0) (pure (0 :: Int)) >>= uncurry (writeArray data_exported)
            pure ())
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 1
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (72 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_receipts)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 2)) (liftA2 (*) (pure (19 :: Int)) (readArray scratch 4))) (liftA2 (*) (pure (7 :: Int)) (liftA2 quot (readArray scratch 4) (pure (17 :: Int))))) (pure (41 :: Int))) >>= writeArray scratch 5
                liftIO $ (liftA2 (-) (liftA2 (+) (((readArray scratch 4) >>= readArray data_stored)) (readArray scratch 5)) (liftA2 rem (liftA2 (+) (readArray scratch 4) (readArray scratch 2)) (pure (5 :: Int)))) >>= writeArray scratch 6
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (0 :: Int))) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (-) (readArray scratch 6) (((readArray scratch 4) >>= readArray data_capacity))) >>= writeArray scratch 7
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (0 :: Int))) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                  pure ()) (do
                  pure ())
                liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (((readArray scratch 4) >>= readArray data_overflow)) (readArray scratch 7)) >>= uncurry (writeArray data_overflow)
                liftIO $ (readArray scratch 7) >>= writeArray scratch 8
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 6) (liftA2 quot (((readArray scratch 4) >>= readArray data_capacity)) (pure (2 :: Int)))) (do
                  liftIO $ (liftA2 (+) (readArray scratch 8) (liftA2 (+) (liftA2 (+) (pure (8 :: Int)) (liftA2 rem (readArray scratch 4) (pure (19 :: Int)))) (liftA2 rem (readArray scratch 4) (pure (9 :: Int))))) >>= writeArray scratch 8
                  pure ()) (do
                  pure ())
                liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (-) (readArray scratch 6) (readArray scratch 8)) >>= uncurry (writeArray data_stored)
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 4) (pure (23 :: Int))) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (((readArray scratch 4) >>= readArray data_exported)) (readArray scratch 8)) >>= uncurry (writeArray data_exported)
                  pure ()) (do
                  liftIO $ liftA2 (,) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (29 :: Int)) (readArray scratch 4)) (pure (17 :: Int))) (pure (1536 :: Int))) (liftA2 (+) (((liftA2 rem (liftA2 (+) (liftA2 (*) (pure (29 :: Int)) (readArray scratch 4)) (pure (17 :: Int))) (pure (1536 :: Int))) >>= readArray data_receipts)) (readArray scratch 8)) >>= uncurry (writeArray data_receipts)
                  pure ())
                pure ())
            liftIO $ (liftA2 (+) (pure (17 :: Int)) (readArray scratch 2)) >>= writeArray scratch 9
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 10) (liftA2 (+) (((readArray scratch 10) >>= readArray data_stored)) (((readArray scratch 10) >>= readArray data_receipts))) >>= uncurry (writeArray data_stored)
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 9)) (liftA2 (*) (pure (5 :: Int)) (((readArray scratch 10) >>= readArray data_stored)))) (liftA2 (*) (pure (7 :: Int)) (((readArray scratch 10) >>= readArray data_exported)))) (liftA2 (*) (pure (3 :: Int)) (((readArray scratch 10) >>= readArray data_overflow)))) (pure (16777213 :: Int))) >>= writeArray scratch 9
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 1)) (readArray scratch 9)) (pure (16777213 :: Int))) >>= writeArray scratch 1
            pure ())
        liftIO (readArray scratch 1) >>= throwE . Returned
        pure ()
  fn_benchmark
