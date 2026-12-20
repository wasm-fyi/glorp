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
  data_keys <- newArray (0, 2111) 0 :: IO (IOUArray Int Int)
  data_changes <- newArray (0, 2111) 0 :: IO (IOUArray Int Int)
  data_balances <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 8) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (41 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (64 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_balances)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (2112 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (21 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (64 :: Int))) >>= uncurry (writeArray data_keys)
                liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (41 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (19 :: Int))) (pure (7 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (79 :: Int))) (pure (37 :: Int))) >>= uncurry (writeArray data_changes)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (132 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (79 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (17 :: Int))) (pure (53 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (23 :: Int)))) (pure (2112 :: Int))) >>= writeArray scratch 6
                whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (readArray scratch 6)) (pure ()) $ do
                  liftIO $ liftA2 (,) (((readArray scratch 4) >>= readArray data_keys)) (liftA2 (+) (((((readArray scratch 4) >>= readArray data_keys)) >>= readArray data_balances)) (((readArray scratch 4) >>= readArray data_changes))) >>= uncurry (writeArray data_balances)
                  liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                  pure ()
                whileIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 4) (readArray scratch 6)) (pure ()) $ do
                  liftIO $ (fmap (+ (-1)) (readArray scratch 4)) >>= writeArray scratch 4
                  liftIO $ liftA2 (,) (((readArray scratch 4) >>= readArray data_keys)) (liftA2 (-) (((((readArray scratch 4) >>= readArray data_keys)) >>= readArray data_balances)) (((readArray scratch 4) >>= readArray data_changes))) >>= uncurry (writeArray data_balances)
                  pure ()
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (8 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                    pure ()) (do
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (3 :: Int))) (liftA2 (*) (readArray scratch 7) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (64 :: Int))) >>= writeArray scratch 8
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 8))) (((readArray scratch 8) >>= readArray data_balances))) (pure (50000 :: Int))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
