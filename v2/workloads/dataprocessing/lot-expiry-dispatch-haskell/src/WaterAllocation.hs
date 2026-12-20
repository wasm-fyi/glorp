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
  data_quantity <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  data_expiry <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  data_item <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 13) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (43 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (76 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (65 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((/=) a b)) (liftA2 rem (readArray scratch 4) (pure (4 :: Int))) (pure (3 :: Int)))))) (do
                  liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (readArray scratch 4) (readArray scratch 1)) (pure (7 :: Int))) (pure (2 :: Int))) >>= \test -> if test /= 0 then (pure (2 :: Int)) else (pure (1 :: Int)))) >>= writeArray scratch 5
                  do
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                    whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (readArray scratch 5)) (do
                      liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                      pure ()) (do
                      liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (5 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (3 :: Int)))) (pure (29 :: Int)))) >>= uncurry (writeArray data_quantity)
                      liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (+) (readArray scratch 4) (pure (2 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (11 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (7 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (12 :: Int)))) >>= uncurry (writeArray data_expiry)
                      liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (3 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (7 :: Int)))) (readArray scratch 1)) (pure (5 :: Int))) >>= uncurry (writeArray data_item)
                      liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                      pure ())
                  pure ()) (do
                  pure ())
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (readArray scratch 2)) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                    pure ()) (do
                    ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 7) >>= readArray data_expiry)) (readArray scratch 4)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 7) >>= readArray data_quantity)) (pure (0 :: Int)))))) (do
                      liftIO $ (liftA2 (+) (readArray scratch 3) (((readArray scratch 7) >>= readArray data_quantity))) >>= writeArray scratch 3
                      liftIO $ liftA2 (,) (readArray scratch 7) (pure (0 :: Int)) >>= uncurry (writeArray data_quantity)
                      pure ()) (do
                      pure ())
                    pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (3 :: Int))) (liftA2 quot (readArray scratch 4) (pure (9 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (5 :: Int))) >>= writeArray scratch 8
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (23 :: Int))) >>= writeArray scratch 9
                liftIO $ (readArray scratch 9) >>= writeArray scratch 10
                whileIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 10) (pure (0 :: Int))) (pure ()) $ do
                  liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 11
                  do
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
                    whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (readArray scratch 2)) (do
                      liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                      pure ()) (do
                      ifIO (((liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 12) >>= readArray data_item)) (readArray scratch 8)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 12) >>= readArray data_quantity)) (pure (0 :: Int)))))) (do
                        ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (pure (0 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 12) >>= readArray data_expiry)) (((readArray scratch 11) >>= readArray data_expiry)))))) (do
                          liftIO $ (readArray scratch 12) >>= writeArray scratch 11
                          pure ()) (do
                          pure ())
                        pure ()) (do
                        pure ())
                      pure ())
                  ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (pure (0 :: Int))) (do
                    throwE BreakFlow
                    pure ()) (do
                    pure ())
                  liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 11) >>= readArray data_quantity)) (readArray scratch 10)) >>= \test -> if test /= 0 then (readArray scratch 10) else (((readArray scratch 11) >>= readArray data_quantity)))) >>= writeArray scratch 13
                  liftIO $ liftA2 (,) (readArray scratch 11) (liftA2 (-) (((readArray scratch 11) >>= readArray data_quantity)) (readArray scratch 13)) >>= uncurry (writeArray data_quantity)
                  liftIO $ (liftA2 (-) (readArray scratch 10) (readArray scratch 13)) >>= writeArray scratch 10
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 11))) (liftA2 (*) (readArray scratch 13) (pure (3 :: Int)))) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 8))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                  pure ()
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 10) (pure (27 :: Int)))) (readArray scratch 3)) (readArray scratch 4)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
