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
  data_real_part <- newArray (0, 1751) 0 :: IO (IOUArray Int Int)
  data_imag_part <- newArray (0, 1751) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 21) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (47 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (*) (readArray scratch 1) (pure (13 :: Int))) (pure (31 :: Int))) (pure (15 :: Int))) >>= writeArray scratch 2
            liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (*) (readArray scratch 1) (pure (17 :: Int))) (pure (29 :: Int))) (pure (14 :: Int))) >>= writeArray scratch 3
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (1752 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (57 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (19 :: Int))) (pure (37 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (16 :: Int))) >>= writeArray scratch 5
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (32 :: Int))) >>= \test -> if test /= 0 then (fmap negate (pure (54 :: Int))) else (liftA2 (-) (liftA2 (*) (pure (36 :: Int)) (liftA2 rem (readArray scratch 5) (pure (4 :: Int)))) (pure (54 :: Int))))) >>= writeArray scratch 6
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (32 :: Int))) >>= \test -> if test /= 0 then (pure (54 :: Int)) else (liftA2 (-) (liftA2 (*) (pure (36 :: Int)) (liftA2 quot (readArray scratch 5) (pure (4 :: Int)))) (pure (54 :: Int))))) >>= writeArray scratch 7
                liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (11 :: Int))) (pure (3 :: Int)))) (pure (29 :: Int))) (pure (14 :: Int))) >>= writeArray scratch 8
                liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (31 :: Int))) (pure (3 :: Int)))) (pure (27 :: Int))) (pure (13 :: Int))) >>= writeArray scratch 9
                liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (liftA2 (+) (readArray scratch 6) (readArray scratch 2)) (readArray scratch 8)) >>= uncurry (writeArray data_real_part)
                liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (liftA2 (+) (readArray scratch 7) (readArray scratch 3)) (readArray scratch 9)) >>= uncurry (writeArray data_imag_part)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (32 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                pure ()) (do
                liftIO $ (liftA2 (+) (readArray scratch 10) (liftA2 (+) (((readArray scratch 12) >>= readArray data_real_part)) (pure (54 :: Int)))) >>= writeArray scratch 10
                liftIO $ (liftA2 (+) (readArray scratch 11) (liftA2 (-) (((readArray scratch 12) >>= readArray data_imag_part)) (pure (54 :: Int)))) >>= writeArray scratch 11
                pure ())
            liftIO $ (liftA2 quot (readArray scratch 10) (pure (32 :: Int))) >>= writeArray scratch 10
            liftIO $ (liftA2 quot (readArray scratch 11) (pure (32 :: Int))) >>= writeArray scratch 11
            do
              liftIO $ (pure (32 :: Int)) >>= writeArray scratch 13
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (pure (1752 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
                pure ()) (do
                liftIO $ (liftA2 (-) (((readArray scratch 13) >>= readArray data_real_part)) (readArray scratch 10)) >>= writeArray scratch 14
                liftIO $ (liftA2 (-) (((readArray scratch 13) >>= readArray data_imag_part)) (readArray scratch 11)) >>= writeArray scratch 15
                liftIO $ (pure (99999 :: Int)) >>= writeArray scratch 16
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 18
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 18) (pure (16 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 18)) >>= writeArray scratch 18
                    pure ()) (do
                    liftIO $ (liftA2 (-) (readArray scratch 14) (liftA2 (-) (liftA2 (*) (pure (36 :: Int)) (liftA2 rem (readArray scratch 18) (pure (4 :: Int)))) (pure (54 :: Int)))) >>= writeArray scratch 19
                    liftIO $ (liftA2 (-) (readArray scratch 15) (liftA2 (-) (liftA2 (*) (pure (36 :: Int)) (liftA2 quot (readArray scratch 18) (pure (4 :: Int)))) (pure (54 :: Int)))) >>= writeArray scratch 20
                    liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 19) (readArray scratch 19)) (liftA2 (*) (readArray scratch 20) (readArray scratch 20))) >>= writeArray scratch 21
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 21) (readArray scratch 16)) (do
                      liftIO $ (readArray scratch 21) >>= writeArray scratch 16
                      liftIO $ (readArray scratch 18) >>= writeArray scratch 17
                      pure ()) (do
                      pure ())
                    pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 17) (pure (7 :: Int)))) (liftA2 rem (readArray scratch 16) (pure (101 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
