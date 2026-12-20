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
  data_drawing <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  data_encoded <- newArray (0, 479) 0 :: IO (IOUArray Int Int)
  data_digits <- newArray (0, 4) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 19) 0 :: IO (IOUArray Int Int)
  let fn_encode arg_length = answer $ do
        liftIO (writeArray scratch 0 arg_length)
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (readArray scratch 0)) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            liftIO $ (liftA2 (-) (readArray scratch 0) (readArray scratch 2)) >>= writeArray scratch 3
            liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 3) (pure (4 :: Int))) >>= \test -> if test /= 0 then (pure (4 :: Int)) else (readArray scratch 3))) >>= writeArray scratch 4
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (5 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 6) (pure (0 :: Int)) >>= uncurry (writeArray data_digits)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (4 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                pure ()) (do
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (readArray scratch 4)) >>= \test -> if test /= 0 then (((liftA2 (+) (readArray scratch 2) (readArray scratch 7)) >>= readArray data_drawing)) else (pure (0 :: Int)))) >>= writeArray scratch 8
                liftIO $ (liftA2 (+) (readArray scratch 5) (readArray scratch 8)) >>= writeArray scratch 5
                do
                  liftIO $ (pure (4 :: Int)) >>= writeArray scratch 9
                  whileIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 9) (pure (0 :: Int))) (do
                    liftIO $ (fmap (+ (-1)) (readArray scratch 9)) >>= writeArray scratch 9
                    pure ()) (do
                    liftIO $ (liftA2 (+) (liftA2 (*) (pure (256 :: Int)) (((readArray scratch 9) >>= readArray data_digits))) (readArray scratch 8)) >>= writeArray scratch 10
                    liftIO $ liftA2 (,) (readArray scratch 9) (liftA2 rem (readArray scratch 10) (pure (85 :: Int))) >>= uncurry (writeArray data_digits)
                    liftIO $ (liftA2 quot (readArray scratch 10) (pure (85 :: Int))) >>= writeArray scratch 8
                    pure ())
                pure ())
            ifIO (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 5) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 4) (pure (4 :: Int)))))) (do
              liftIO $ liftA2 (,) (readArray scratch 1) (pure (122 :: Int)) >>= uncurry (writeArray data_encoded)
              liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
              pure ()) (do
              do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (liftA2 (+) (readArray scratch 4) (pure (1 :: Int)))) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                  pure ()) (do
                  liftIO $ liftA2 (,) (readArray scratch 1) (liftA2 (+) (pure (33 :: Int)) (((readArray scratch 11) >>= readArray data_digits))) >>= uncurry (writeArray data_encoded)
                  liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
                  pure ())
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (3 :: Int))) >>= writeArray scratch 2
            pure ())
        liftIO (readArray scratch 1) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 12
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (pure (253 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
            pure ()) (do
            liftIO $ (liftA2 (+) (pure (39 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (71 :: Int)) (readArray scratch 13)) (liftA2 (*) (pure (29 :: Int)) (liftA2 quot (readArray scratch 13) (pure (7 :: Int))))) (pure (319 :: Int)))) >>= writeArray scratch 14
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 15) (readArray scratch 14)) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 15)) >>= writeArray scratch 15
                pure ()) (do
                liftIO $ (liftA2 quot (readArray scratch 15) (pure (4 :: Int))) >>= writeArray scratch 16
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (readArray scratch 16) (liftA2 (*) (pure (3 :: Int)) (readArray scratch 13))) (pure (11 :: Int))) (pure (2 :: Int))) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (19 :: Int)) (readArray scratch 15)) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 13))) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 16))) (pure (256 :: Int))))) >>= writeArray scratch 17
                liftIO $ liftA2 (,) (readArray scratch 15) (readArray scratch 17) >>= uncurry (writeArray data_drawing)
                pure ())
            liftIO $ (((readArray scratch 14) >>= \arg_0 -> fn_encode arg_0)) >>= writeArray scratch 18
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 19) (readArray scratch 18)) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 19)) >>= writeArray scratch 19
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 12)) (((readArray scratch 19) >>= readArray data_encoded))) (liftA2 rem (readArray scratch 19) (pure (17 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 12
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 12)) (readArray scratch 18)) (pure (16777213 :: Int))) >>= writeArray scratch 12
            pure ())
        liftIO (readArray scratch 12) >>= throwE . Returned
        pure ()
  fn_benchmark
