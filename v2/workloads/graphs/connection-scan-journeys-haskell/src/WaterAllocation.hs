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
  data_destination <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  data_origin <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  data_departure <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  data_arrival <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  data_labels <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  data_boardings <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (23 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (768 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (29 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (17 :: Int))) (pure (7 :: Int)))) (pure (48 :: Int))) >>= writeArray scratch 3
                liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (11 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (5 :: Int)))) (pure (15 :: Int)))) >>= writeArray scratch 4
                liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray data_origin)
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (readArray scratch 3) (readArray scratch 4)) (pure (48 :: Int))) >>= uncurry (writeArray data_destination)
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (3 :: Int))) (liftA2 rem (liftA2 (+) (readArray scratch 2) (readArray scratch 1)) (pure (3 :: Int)))) >>= uncurry (writeArray data_departure)
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (+) (liftA2 (+) (((readArray scratch 2) >>= readArray data_departure)) (pure (9 :: Int))) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 4))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (7 :: Int))) (readArray scratch 1)) (pure (37 :: Int)))) >>= uncurry (writeArray data_arrival)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (81 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (48 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 6) (pure (8192 :: Int)) >>= uncurry (writeArray data_labels)
                    liftIO $ liftA2 (,) (readArray scratch 6) (pure (1024 :: Int)) >>= uncurry (writeArray data_boardings)
                    pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (48 :: Int))) >>= writeArray scratch 7
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (73 :: Int)))) (pure (1320 :: Int))) >>= writeArray scratch 8
                liftIO $ liftA2 (,) (readArray scratch 7) (readArray scratch 8) >>= uncurry (writeArray data_labels)
                liftIO $ liftA2 (,) (readArray scratch 7) (pure (0 :: Int)) >>= uncurry (writeArray data_boardings)
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (pure (768 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                    pure ()) (do
                    liftIO $ (((readArray scratch 9) >>= readArray data_origin)) >>= writeArray scratch 10
                    liftIO $ (((readArray scratch 9) >>= readArray data_destination)) >>= writeArray scratch 11
                    liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 10) >>= readArray data_boardings)) (pure (0 :: Int))) >>= \test -> if test /= 0 then (liftA2 (+) (pure (4 :: Int)) (liftA2 rem (readArray scratch 10) (pure (7 :: Int)))) else (pure (0 :: Int)))) >>= writeArray scratch 12
                    ifIO (liftA2 (\a b -> fromEnum ((<=) a b)) (liftA2 (+) (((readArray scratch 10) >>= readArray data_labels)) (readArray scratch 12)) (((readArray scratch 9) >>= readArray data_departure))) (do
                      liftIO $ (liftA2 (+) (((readArray scratch 10) >>= readArray data_boardings)) (pure (1 :: Int))) >>= writeArray scratch 13
                      ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 9) >>= readArray data_arrival)) (((readArray scratch 11) >>= readArray data_labels))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (((liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 9) >>= readArray data_arrival)) (((readArray scratch 11) >>= readArray data_labels))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (((readArray scratch 11) >>= readArray data_boardings))))))))) (do
                        liftIO $ liftA2 (,) (readArray scratch 11) (((readArray scratch 9) >>= readArray data_arrival)) >>= uncurry (writeArray data_labels)
                        liftIO $ liftA2 (,) (readArray scratch 11) (readArray scratch 13) >>= uncurry (writeArray data_boardings)
                        pure ()) (do
                        pure ())
                      pure ()) (do
                      pure ())
                    pure ())
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (pure (48 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                    pure ()) (do
                    liftIO $ (((liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 14) >>= readArray data_labels)) (pure (8192 :: Int))) >>= \test -> if test /= 0 then (liftA2 (+) (pure (41 :: Int)) (readArray scratch 14)) else (liftA2 (+) (liftA2 (-) (((readArray scratch 14) >>= readArray data_labels)) (readArray scratch 8)) (liftA2 (*) (pure (101 :: Int)) (((readArray scratch 14) >>= readArray data_boardings)))))) >>= writeArray scratch 15
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 0)) (readArray scratch 15)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
