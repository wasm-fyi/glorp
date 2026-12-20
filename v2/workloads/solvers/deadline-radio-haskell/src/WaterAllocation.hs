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
  data_remaining <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_due <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 8) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 0
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 3
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (980 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
            pure ()) (do
            ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (900 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (readArray scratch 4) (pure (7 :: Int))) (pure (2 :: Int)))))) (do
              liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (readArray scratch 4) (pure (47 :: Int))) (pure (4 :: Int))) >>= \test -> if test /= 0 then (pure (2 :: Int)) else (pure (1 :: Int)))) >>= writeArray scratch 5
              do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (readArray scratch 5)) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                  pure ()) (do
                  liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (3 :: Int)))) (pure (7 :: Int)))) >>= uncurry (writeArray data_remaining)
                  liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 (+) (liftA2 (+) (readArray scratch 4) (pure (5 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (11 :: Int)))) (pure (46 :: Int)))) >>= uncurry (writeArray data_due)
                  liftIO $ (fmap (+ (1)) (readArray scratch 0)) >>= writeArray scratch 0
                  pure ())
              pure ()) (do
              pure ())
            liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 7
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (readArray scratch 0)) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                pure ()) (do
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 8) >>= readArray data_remaining)) (pure (0 :: Int))) (do
                  ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 8) >>= readArray data_due)) (readArray scratch 4)) (do
                    liftIO $ liftA2 (,) (readArray scratch 8) (pure (0 :: Int)) >>= uncurry (writeArray data_remaining)
                    liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                    pure ()) (do
                    ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (0 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 8) >>= readArray data_due)) (((readArray scratch 7) >>= readArray data_due)))))) (do
                      liftIO $ (readArray scratch 8) >>= writeArray scratch 7
                      pure ()) (do
                      pure ())
                    pure ())
                  pure ()) (do
                  pure ())
                pure ())
            ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 7) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 7) (fmap (+ (-1)) (((readArray scratch 7) >>= readArray data_remaining))) >>= uncurry (writeArray data_remaining)
              ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 7) >>= readArray data_remaining)) (pure (0 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 7) (pure (13 :: Int)))) (readArray scratch 4)) (pure (16777213 :: Int))) >>= writeArray scratch 3
                pure ()) (do
                pure ())
              pure ()) (do
              pure ())
            pure ())
        liftIO (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 2) (pure (43 :: Int)))) (pure (16777213 :: Int))) >>= throwE . Returned
        pure ()
  fn_benchmark
