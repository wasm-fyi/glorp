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
  data_long_delay <- newArray (0, 388) 0 :: IO (IOUArray Int Int)
  data_short_delay <- newArray (0, 232) 0 :: IO (IOUArray Int Int)
  data_diffusion <- newArray (0, 70) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 16) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (19 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (389 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_long_delay)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (233 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_short_delay)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (71 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 4) (pure (0 :: Int)) >>= uncurry (writeArray data_diffusion)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (4900 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 5) (liftA2 (+) (pure (19 :: Int)) (readArray scratch 1))) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (32 :: Int))) (pure (11 :: Int)))) (pure (511 :: Int))) >>= writeArray scratch 6
                liftIO $ (liftA2 (*) (liftA2 (-) (readArray scratch 6) (pure (255 :: Int))) (pure (9 :: Int))) >>= writeArray scratch 7
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (readArray scratch 5) (pure (317 :: Int))) (pure (3 :: Int))) (do
                  liftIO $ (liftA2 (+) (readArray scratch 7) (pure (3390 :: Int))) >>= writeArray scratch 7
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 rem (readArray scratch 5) (pure (389 :: Int))) >>= writeArray scratch 8
                liftIO $ (liftA2 rem (readArray scratch 5) (pure (233 :: Int))) >>= writeArray scratch 9
                liftIO $ (liftA2 rem (readArray scratch 5) (pure (71 :: Int))) >>= writeArray scratch 10
                liftIO $ (((readArray scratch 8) >>= readArray data_long_delay)) >>= writeArray scratch 11
                liftIO $ (((readArray scratch 9) >>= readArray data_short_delay)) >>= writeArray scratch 12
                liftIO $ (((readArray scratch 10) >>= readArray data_diffusion)) >>= writeArray scratch 13
                liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (readArray scratch 7) (liftA2 quot (liftA2 (*) (readArray scratch 11) (liftA2 (+) (pure (23 :: Int)) (readArray scratch 1))) (pure (64 :: Int)))) >>= uncurry (writeArray data_long_delay)
                liftIO $ liftA2 (,) (readArray scratch 9) (liftA2 (+) (readArray scratch 7) (liftA2 quot (liftA2 (*) (readArray scratch 12) (liftA2 (-) (pure (37 :: Int)) (readArray scratch 1))) (pure (64 :: Int)))) >>= uncurry (writeArray data_short_delay)
                liftIO $ (liftA2 quot (liftA2 (+) (readArray scratch 11) (readArray scratch 12)) (pure (2 :: Int))) >>= writeArray scratch 14
                liftIO $ liftA2 (,) (readArray scratch 10) (liftA2 (+) (readArray scratch 14) (liftA2 quot (liftA2 (*) (readArray scratch 13) (pure (17 :: Int))) (pure (32 :: Int)))) >>= uncurry (writeArray data_diffusion)
                liftIO $ (liftA2 (-) (readArray scratch 13) (liftA2 quot (liftA2 (*) (readArray scratch 14) (pure (17 :: Int))) (pure (32 :: Int)))) >>= writeArray scratch 15
                liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (readArray scratch 7) (pure (3 :: Int))) (liftA2 (*) (readArray scratch 15) (pure (5 :: Int)))) (pure (8 :: Int))) >>= writeArray scratch 16
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 5) (pure (11 :: Int))) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 16)) (pure (16000 :: Int))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                  pure ()) (do
                  pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
