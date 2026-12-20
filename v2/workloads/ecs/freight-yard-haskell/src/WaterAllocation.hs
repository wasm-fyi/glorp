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
  data_cargo <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_destination <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_urgency <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_lane <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_distance <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_fuel <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_delay <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_rejects <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 8) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 0
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (pure (3072 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 0)) >>= writeArray scratch 0
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 (+) (liftA2 rem (liftA2 (*) (readArray scratch 0) (pure (41 :: Int))) (pure (113 :: Int))) (pure (1 :: Int))) >>= uncurry (writeArray data_cargo)
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 rem (liftA2 quot (readArray scratch 0) (pure (7 :: Int))) (pure (12 :: Int))) >>= uncurry (writeArray data_destination)
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 rem (liftA2 quot (readArray scratch 0) (pure (11 :: Int))) (pure (9 :: Int))) >>= uncurry (writeArray data_urgency)
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 rem (readArray scratch 0) (pure (12 :: Int))) >>= uncurry (writeArray data_lane)
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 rem (liftA2 (*) (readArray scratch 0) (pure (11 :: Int))) (pure (111 :: Int))) >>= uncurry (writeArray data_distance)
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 (+) (pure (83 :: Int)) (liftA2 rem (readArray scratch 0) (pure (79 :: Int)))) >>= uncurry (writeArray data_fuel)
            liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 rem (readArray scratch 0) (pure (5 :: Int))) >>= uncurry (writeArray data_delay)
            liftIO $ liftA2 (,) (readArray scratch 0) (pure (0 :: Int)) >>= uncurry (writeArray data_rejects)
            pure ())
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 1
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (72 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            liftIO $ (liftA2 (+) (pure (17 :: Int)) (readArray scratch 2)) >>= writeArray scratch 3
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (3072 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 4) >>= readArray data_delay)) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (+) (((readArray scratch 4) >>= readArray data_cargo)) (liftA2 (*) (pure (3 :: Int)) (((readArray scratch 4) >>= readArray data_lane)))) (readArray scratch 2)) (pure (13 :: Int))) (pure (1 :: Int))) >>= writeArray scratch 5
                  ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 5) (((readArray scratch 4) >>= readArray data_fuel))) (do
                    liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (pure (91 :: Int)) (liftA2 rem (((readArray scratch 4) >>= readArray data_cargo)) (pure (17 :: Int)))) >>= uncurry (writeArray data_fuel)
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (-) (((readArray scratch 4) >>= readArray data_fuel)) (readArray scratch 5)) >>= uncurry (writeArray data_fuel)
                    liftIO $ (liftA2 (+) (liftA2 (+) (((readArray scratch 4) >>= readArray data_distance)) (((readArray scratch 4) >>= readArray data_urgency))) (pure (1 :: Int))) >>= writeArray scratch 6
                    liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 rem (liftA2 (+) (((readArray scratch 4) >>= readArray data_lane)) (liftA2 (*) (liftA2 quot (readArray scratch 6) (pure (120 :: Int))) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (((readArray scratch 4) >>= readArray data_urgency)) (pure (3 :: Int)))))) (pure (12 :: Int))) >>= uncurry (writeArray data_lane)
                    liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 rem (readArray scratch 6) (pure (120 :: Int))) >>= uncurry (writeArray data_distance)
                    pure ())
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((readArray scratch 4) >>= readArray data_delay)) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 4) (fmap (+ (-1)) (((readArray scratch 4) >>= readArray data_delay))) >>= uncurry (writeArray data_delay)
                  pure ()) (do
                  ifIO (((liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 4) >>= readArray data_lane)) (((readArray scratch 4) >>= readArray data_destination))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 4) >>= readArray data_distance)) (pure (16 :: Int)))))) (do
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (readArray scratch 2) (((readArray scratch 4) >>= readArray data_fuel))) (((readArray scratch 4) >>= readArray data_urgency))) (pure (7 :: Int))) >>= writeArray scratch 7
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (2 :: Int))) (do
                      liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (pure (2 :: Int)) (readArray scratch 7)) >>= uncurry (writeArray data_delay)
                      liftIO $ liftA2 (,) (readArray scratch 4) (fmap (+ (1)) (((readArray scratch 4) >>= readArray data_rejects))) >>= uncurry (writeArray data_rejects)
                      pure ()) (do
                      liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 rem (liftA2 (+) (((readArray scratch 4) >>= readArray data_destination)) (pure (5 :: Int))) (pure (12 :: Int))) >>= uncurry (writeArray data_destination)
                      liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 rem (liftA2 (+) (((readArray scratch 4) >>= readArray data_urgency)) (pure (2 :: Int))) (pure (9 :: Int))) >>= uncurry (writeArray data_urgency)
                      liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (*) (((readArray scratch 4) >>= readArray data_cargo)) (pure (11 :: Int))) (readArray scratch 7)) (pure (113 :: Int))) (pure (1 :: Int))) >>= uncurry (writeArray data_cargo)
                      pure ())
                    pure ()) (do
                    pure ())
                  pure ())
                liftIO $ (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (((readArray scratch 4) >>= readArray data_distance)) (liftA2 (*) (pure (7 :: Int)) (((readArray scratch 4) >>= readArray data_lane)))) (liftA2 (*) (pure (11 :: Int)) (((readArray scratch 4) >>= readArray data_rejects)))) (((readArray scratch 4) >>= readArray data_cargo))) (liftA2 (*) (pure (5 :: Int)) (((readArray scratch 4) >>= readArray data_destination)))) >>= writeArray scratch 8
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 3)) (readArray scratch 8)) (pure (16777213 :: Int))) >>= writeArray scratch 3
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 1)) (readArray scratch 3)) (pure (16777213 :: Int))) >>= writeArray scratch 1
            pure ())
        liftIO (readArray scratch 1) >>= throwE . Returned
        pure ()
  fn_benchmark
