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
  data_snow <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  data_frozen <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 12) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (33 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (48 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (410 :: Int)) (liftA2 (*) (readArray scratch 2) (pure (13 :: Int)))) >>= uncurry (writeArray data_snow)
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (39 :: Int)) >>= uncurry (writeArray data_frozen)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (180 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ (liftA2 (-) (liftA2 quot (readArray scratch 3) (pure (6 :: Int))) (pure (15 :: Int))) >>= writeArray scratch 4
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (48 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                    pure ()) (do
                    liftIO $ (liftA2 (-) (liftA2 (-) (liftA2 (+) (readArray scratch 4) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (17 :: Int)))) (pure (8 :: Int))) (liftA2 quot (readArray scratch 5) (pure (11 :: Int)))) >>= writeArray scratch 6
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (19 :: Int))) (pure (11 :: Int)))) (pure (38 :: Int))) >>= writeArray scratch 7
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                    ifIO (liftA2 (\a b -> fromEnum ((<=) a b)) (readArray scratch 6) (pure (0 :: Int))) (do
                      liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (((readArray scratch 5) >>= readArray data_snow)) (readArray scratch 7)) >>= uncurry (writeArray data_snow)
                      liftIO $ (liftA2 (-) (((readArray scratch 5) >>= readArray data_frozen)) (readArray scratch 6)) >>= writeArray scratch 9
                      liftIO $ liftA2 (,) (readArray scratch 5) (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 9) (pure (90 :: Int))) >>= \test -> if test /= 0 then (pure (90 :: Int)) else (readArray scratch 9))) >>= uncurry (writeArray data_frozen)
                      pure ()) (do
                      liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 6) (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (readArray scratch 5) (pure (4 :: Int))))) (liftA2 quot (readArray scratch 7) (pure (3 :: Int)))) >>= writeArray scratch 10
                      liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 10) (((readArray scratch 5) >>= readArray data_frozen))) >>= \test -> if test /= 0 then (((readArray scratch 5) >>= readArray data_frozen)) else (readArray scratch 10))) >>= writeArray scratch 11
                      liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (-) (((readArray scratch 5) >>= readArray data_frozen)) (readArray scratch 11)) >>= uncurry (writeArray data_frozen)
                      liftIO $ (liftA2 (-) (readArray scratch 10) (readArray scratch 11)) >>= writeArray scratch 10
                      liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 10) (((readArray scratch 5) >>= readArray data_snow))) >>= \test -> if test /= 0 then (((readArray scratch 5) >>= readArray data_snow)) else (readArray scratch 10))) >>= writeArray scratch 12
                      liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (-) (((readArray scratch 5) >>= readArray data_snow)) (readArray scratch 12)) >>= uncurry (writeArray data_snow)
                      liftIO $ (liftA2 (+) (readArray scratch 12) (readArray scratch 7)) >>= writeArray scratch 8
                      pure ())
                    ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 3) (pure (3 :: Int))) (pure (0 :: Int))) (do
                      liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 8) (pure (17 :: Int)))) (((readArray scratch 5) >>= readArray data_snow))) (liftA2 (*) (((readArray scratch 5) >>= readArray data_frozen)) (pure (3 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                      pure ()) (do
                      pure ())
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
