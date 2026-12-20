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
  data_frame <- newArray (0, 599) 0 :: IO (IOUArray Int Int)
  data_encoded <- newArray (0, 1203) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 16) 0 :: IO (IOUArray Int Int)
  let fn_write_frame arg_length = answer $ do
        liftIO (writeArray scratch 0 arg_length)
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
        liftIO $ liftA2 (,) (readArray scratch 1) (pure (192 :: Int)) >>= uncurry (writeArray data_encoded)
        liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (readArray scratch 0)) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            liftIO $ (((readArray scratch 2) >>= readArray data_frame)) >>= writeArray scratch 3
            ifIO (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 3) (pure (192 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 3) (pure (219 :: Int)))))) (do
              liftIO $ liftA2 (,) (readArray scratch 1) (pure (219 :: Int)) >>= uncurry (writeArray data_encoded)
              liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
              liftIO $ liftA2 (,) (readArray scratch 1) (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 3) (pure (192 :: Int))) >>= \test -> if test /= 0 then (pure (220 :: Int)) else (pure (221 :: Int)))) >>= uncurry (writeArray data_encoded)
              pure ()) (do
              liftIO $ liftA2 (,) (readArray scratch 1) (readArray scratch 3) >>= uncurry (writeArray data_encoded)
              pure ())
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ())
        liftIO $ liftA2 (,) (readArray scratch 1) (pure (192 :: Int)) >>= uncurry (writeArray data_encoded)
        liftIO (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= throwE . Returned
        pure ()
      fn_decode_frame arg_size arg_digest_before = answer $ do
        liftIO (writeArray scratch 4 arg_size)
        liftIO (writeArray scratch 5 arg_digest_before)
        liftIO $ (pure (1 :: Int)) >>= writeArray scratch 6
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
        liftIO $ (readArray scratch 5) >>= writeArray scratch 8
        whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (liftA2 (-) (readArray scratch 4) (pure (1 :: Int)))) (pure ()) $ do
          liftIO $ (((readArray scratch 6) >>= readArray data_encoded)) >>= writeArray scratch 9
          liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
          ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 9) (pure (219 :: Int))) (do
            liftIO $ (((readArray scratch 6) >>= readArray data_encoded)) >>= writeArray scratch 10
            liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
            ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 10) (pure (220 :: Int))) (do
              liftIO $ (pure (192 :: Int)) >>= writeArray scratch 9
              pure ()) (do
              ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 10) (pure (221 :: Int))) (do
                liftIO $ (pure (219 :: Int)) >>= writeArray scratch 9
                pure ()) (do
                liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
                pure ())
              pure ())
            pure ()) (do
            pure ())
          ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((readArray scratch 7) >>= readArray data_frame)) (readArray scratch 9)) (do
            liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
            pure ()) (do
            pure ())
          liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (31 :: Int))) (readArray scratch 9)) (liftA2 rem (readArray scratch 7) (pure (29 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 8
          liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
          pure ()
        liftIO (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (11 :: Int)))) (readArray scratch 7)) (pure (16777213 :: Int))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 11
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (321 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
            pure ()) (do
            liftIO $ (liftA2 (+) (pure (19 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 12) (pure (41 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 12) (pure (7 :: Int))) (pure (13 :: Int)))) (pure (552 :: Int)))) >>= writeArray scratch 13
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (readArray scratch 13)) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 14) (pure (13 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 14) (pure (17 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 12) (pure (7 :: Int)))) (pure (256 :: Int))) >>= writeArray scratch 15
                liftIO $ liftA2 (,) (readArray scratch 14) (((liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 14) (pure (47 :: Int))) (pure (7 :: Int))) >>= \test -> if test /= 0 then (pure (192 :: Int)) else (readArray scratch 15))) >>= uncurry (writeArray data_frame)
                pure ())
            liftIO $ (((readArray scratch 13) >>= \arg_0 -> fn_write_frame arg_0)) >>= writeArray scratch 16
            liftIO $ (((readArray scratch 16) >>= \arg_0 -> (readArray scratch 11) >>= \arg_1 -> fn_decode_frame arg_0 arg_1)) >>= writeArray scratch 11
            pure ())
        liftIO (readArray scratch 11) >>= throwE . Returned
        pure ()
  fn_benchmark
