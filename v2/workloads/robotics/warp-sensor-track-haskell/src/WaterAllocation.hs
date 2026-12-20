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
  data_previous <- newArray (0, 64) 0 :: IO (IOUArray Int Int)
  data_current <- newArray (0, 64) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 16) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (1000000 :: Int)) >>= writeArray scratch 0
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 1
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (91 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (65 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 0) >>= uncurry (writeArray data_previous)
                pure ())
            liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_previous)
            do
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (65 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (65 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 5) (readArray scratch 0) >>= uncurry (writeArray data_current)
                    pure ())
                liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 4) (pure (9 :: Int))) >>= \test -> if test /= 0 then (liftA2 (-) (readArray scratch 4) (pure (9 :: Int))) else (pure (1 :: Int)))) >>= writeArray scratch 6
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (55 :: Int))) >>= \test -> if test /= 0 then (liftA2 (+) (readArray scratch 4) (pure (9 :: Int))) else (pure (64 :: Int)))) >>= writeArray scratch 7
                liftIO $ (liftA2 (+) (readArray scratch 4) (liftA2 rem (readArray scratch 2) (pure (7 :: Int)))) >>= writeArray scratch 8
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (13 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 8) (pure (9 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int)))) (pure (97 :: Int))) >>= writeArray scratch 9
                do
                  liftIO $ (readArray scratch 6) >>= writeArray scratch 10
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (liftA2 (+) (readArray scratch 7) (pure (1 :: Int)))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
                    pure ()) (do
                    liftIO $ (liftA2 (+) (readArray scratch 10) (liftA2 rem (liftA2 (+) (readArray scratch 2) (liftA2 quot (readArray scratch 10) (pure (13 :: Int)))) (pure (7 :: Int)))) >>= writeArray scratch 11
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 11) (pure (13 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 11) (pure (9 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int)))) (pure (97 :: Int))) >>= writeArray scratch 12
                    liftIO $ (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray data_previous)) >>= writeArray scratch 13
                    liftIO $ (readArray scratch 13) >>= writeArray scratch 14
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (+) (((readArray scratch 10) >>= readArray data_previous)) (pure (5 :: Int))) (readArray scratch 14)) (do
                      liftIO $ (liftA2 (+) (((readArray scratch 10) >>= readArray data_previous)) (pure (5 :: Int))) >>= writeArray scratch 14
                      pure ()) (do
                      pure ())
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (+) (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray data_current)) (pure (5 :: Int))) (readArray scratch 14)) (do
                      liftIO $ (liftA2 (+) (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray data_current)) (pure (5 :: Int))) >>= writeArray scratch 14
                      pure ()) (do
                      pure ())
                    liftIO $ (((liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 9) (readArray scratch 12)) >>= \test -> if test /= 0 then (liftA2 (-) (readArray scratch 9) (readArray scratch 12)) else (liftA2 (-) (readArray scratch 12) (readArray scratch 9)))) >>= writeArray scratch 15
                    liftIO $ liftA2 (,) (readArray scratch 10) (liftA2 (+) (readArray scratch 14) (readArray scratch 15)) >>= uncurry (writeArray data_current)
                    pure ())
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 16) (pure (65 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 16)) >>= writeArray scratch 16
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 16) (((readArray scratch 16) >>= readArray data_current)) >>= uncurry (writeArray data_previous)
                    pure ())
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int))) (liftA2 (*) (pure (11 :: Int)) (((pure (64 :: Int)) >>= readArray data_previous)))) (readArray scratch 2)) (pure (16777213 :: Int))) >>= writeArray scratch 1
            pure ())
        liftIO (readArray scratch 1) >>= throwE . Returned
        pure ()
  fn_benchmark
