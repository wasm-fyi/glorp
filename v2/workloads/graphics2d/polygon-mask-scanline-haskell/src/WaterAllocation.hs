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
  data_x <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  data_y <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  data_crossing <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  data_raster <- newArray (0, 4607) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 26) 0 :: IO (IOUArray Int Int)
  let fn_blend arg_asset arg_layer = answer $ do
        liftIO (writeArray scratch 0 arg_asset)
        liftIO (writeArray scratch 1 arg_layer)
        liftIO $ (liftA2 (+) (pure (38 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (3 :: Int)))) (pure (18 :: Int)))) >>= writeArray scratch 2
        liftIO $ (liftA2 (+) (pure (18 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (5 :: Int)))) (pure (12 :: Int)))) >>= writeArray scratch 3
        liftIO $ (liftA2 (+) (pure (10 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (11 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (17 :: Int)))) >>= writeArray scratch 4
        liftIO $ (liftA2 (+) (pure (4 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (2 :: Int)))) (pure (8 :: Int)))) >>= writeArray scratch 5
        liftIO $ liftA2 (,) (pure (0 :: Int)) (liftA2 (-) (readArray scratch 2) (readArray scratch 4)) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (0 :: Int)) (liftA2 (-) (readArray scratch 3) (pure (2 :: Int))) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (1 :: Int)) (liftA2 (-) (readArray scratch 2) (readArray scratch 5)) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (1 :: Int)) (liftA2 (-) (readArray scratch 3) (pure (4 :: Int))) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (2 :: Int)) (liftA2 (-) (readArray scratch 2) (liftA2 quot (liftA2 (*) (readArray scratch 4) (pure (2 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (2 :: Int)) (liftA2 (-) (readArray scratch 3) (liftA2 quot (liftA2 (*) (readArray scratch 4) (pure (2 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (3 :: Int)) (readArray scratch 2) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (3 :: Int)) (liftA2 (-) (readArray scratch 3) (readArray scratch 5)) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (4 :: Int)) (liftA2 (+) (readArray scratch 2) (liftA2 quot (liftA2 (*) (readArray scratch 4) (pure (2 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (4 :: Int)) (liftA2 (-) (readArray scratch 3) (liftA2 quot (liftA2 (*) (readArray scratch 4) (pure (2 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (5 :: Int)) (liftA2 (+) (readArray scratch 2) (readArray scratch 5)) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (5 :: Int)) (liftA2 (-) (readArray scratch 3) (pure (3 :: Int))) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (6 :: Int)) (liftA2 (+) (readArray scratch 2) (readArray scratch 4)) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (6 :: Int)) (readArray scratch 3) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (7 :: Int)) (liftA2 (+) (readArray scratch 2) (readArray scratch 5)) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (7 :: Int)) (liftA2 (+) (readArray scratch 3) (pure (3 :: Int))) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (8 :: Int)) (liftA2 (+) (readArray scratch 2) (liftA2 quot (liftA2 (*) (readArray scratch 4) (pure (2 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (8 :: Int)) (liftA2 (+) (readArray scratch 3) (liftA2 quot (liftA2 (*) (readArray scratch 4) (pure (2 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (9 :: Int)) (readArray scratch 2) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (9 :: Int)) (liftA2 (+) (readArray scratch 3) (readArray scratch 5)) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (10 :: Int)) (liftA2 (-) (readArray scratch 2) (liftA2 quot (liftA2 (*) (readArray scratch 4) (pure (2 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (10 :: Int)) (liftA2 (+) (readArray scratch 3) (liftA2 quot (liftA2 (*) (readArray scratch 4) (pure (2 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_y)
        liftIO $ liftA2 (,) (pure (11 :: Int)) (liftA2 (-) (readArray scratch 2) (readArray scratch 5)) >>= uncurry (writeArray data_x)
        liftIO $ liftA2 (,) (pure (11 :: Int)) (liftA2 (+) (readArray scratch 3) (pure (4 :: Int))) >>= uncurry (writeArray data_y)
        liftIO $ (liftA2 (+) (pure (47 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (5 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (23 :: Int)))) (pure (128 :: Int)))) >>= writeArray scratch 6
        liftIO $ (liftA2 (+) (pure (64 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (192 :: Int)))) >>= writeArray scratch 7
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (48 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
            pure ()) (do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (2 :: Int))) (pure (1 :: Int))) >>= writeArray scratch 10
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (pure (12 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 11) (pure (1 :: Int))) (pure (12 :: Int))) >>= writeArray scratch 12
                liftIO $ (readArray scratch 11) >>= writeArray scratch 13
                liftIO $ (readArray scratch 12) >>= writeArray scratch 14
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 13) >>= readArray data_y)) (((readArray scratch 14) >>= readArray data_y))) (do
                  liftIO $ (readArray scratch 12) >>= writeArray scratch 13
                  liftIO $ (readArray scratch 11) >>= writeArray scratch 14
                  pure ()) (do
                  pure ())
                ifIO (((liftA2 (\a b -> fromEnum ((<=) a b)) (liftA2 (*) (pure (2 :: Int)) (((readArray scratch 13) >>= readArray data_y))) (readArray scratch 10)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (liftA2 (*) (pure (2 :: Int)) (((readArray scratch 14) >>= readArray data_y))))))) (do
                  liftIO $ (liftA2 (*) (pure (2 :: Int)) (liftA2 (-) (((readArray scratch 14) >>= readArray data_y)) (((readArray scratch 13) >>= readArray data_y)))) >>= writeArray scratch 15
                  liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 (*) (pure (2 :: Int)) (((readArray scratch 13) >>= readArray data_x))) (readArray scratch 15)) (liftA2 (*) (liftA2 (*) (pure (2 :: Int)) (liftA2 (-) (((readArray scratch 14) >>= readArray data_x)) (((readArray scratch 13) >>= readArray data_x)))) (liftA2 (-) (readArray scratch 10) (liftA2 (*) (pure (2 :: Int)) (((readArray scratch 13) >>= readArray data_y)))))) >>= writeArray scratch 16
                  liftIO $ (liftA2 quot (liftA2 (-) (liftA2 (+) (readArray scratch 16) (readArray scratch 15)) (pure (1 :: Int))) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 15))) >>= writeArray scratch 17
                  liftIO $ (readArray scratch 9) >>= writeArray scratch 18
                  whileIO (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 18) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 17) (((liftA2 (-) (readArray scratch 18) (pure (1 :: Int))) >>= readArray data_crossing)))))) (pure ()) $ do
                    liftIO $ liftA2 (,) (readArray scratch 18) (((liftA2 (-) (readArray scratch 18) (pure (1 :: Int))) >>= readArray data_crossing)) >>= uncurry (writeArray data_crossing)
                    liftIO $ (fmap (+ (-1)) (readArray scratch 18)) >>= writeArray scratch 18
                    pure ()
                  liftIO $ liftA2 (,) (readArray scratch 18) (readArray scratch 17) >>= uncurry (writeArray data_crossing)
                  liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                  pure ()) (do
                  pure ())
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
            whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (+) (readArray scratch 19) (pure (1 :: Int))) (readArray scratch 9)) (pure ()) $ do
              do
                liftIO $ (((readArray scratch 19) >>= readArray data_crossing)) >>= writeArray scratch 20
                whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 20) (((liftA2 (+) (readArray scratch 19) (pure (1 :: Int))) >>= readArray data_crossing))) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 20)) >>= writeArray scratch 20
                  pure ()) (do
                  liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (96 :: Int))) (readArray scratch 20)) >>= writeArray scratch 21
                  liftIO $ liftA2 (,) (readArray scratch 21) (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (*) (((readArray scratch 21) >>= readArray data_raster)) (liftA2 (-) (pure (255 :: Int)) (readArray scratch 6))) (liftA2 (*) (readArray scratch 7) (readArray scratch 6))) (pure (127 :: Int))) (pure (255 :: Int))) >>= uncurry (writeArray data_raster)
                  pure ())
              liftIO $ (liftA2 (+) (readArray scratch 19) (pure (2 :: Int))) >>= writeArray scratch 19
              pure ()
            pure ())
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 22
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 23
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 23) (pure (31 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 23)) >>= writeArray scratch 23
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 24
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 24) (pure (4608 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 24)) >>= writeArray scratch 24
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 24) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 rem (readArray scratch 24) (pure (96 :: Int))) (pure (3 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 24) (pure (96 :: Int))) (pure (7 :: Int)))) (liftA2 (*) (readArray scratch 23) (pure (13 :: Int)))) (pure (53 :: Int))) >>= uncurry (writeArray data_raster)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 25
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 25) (pure (8 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 25)) >>= writeArray scratch 25
                pure ()) (do
                void . liftIO $ ((readArray scratch 23) >>= \arg_0 -> (readArray scratch 25) >>= \arg_1 -> fn_blend arg_0 arg_1)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 26
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 26) (pure (4608 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 26)) >>= writeArray scratch 26
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 22) (pure (31 :: Int))) (((readArray scratch 26) >>= readArray data_raster))) (liftA2 rem (readArray scratch 26) (pure (17 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 22
                pure ())
            pure ())
        liftIO (readArray scratch 22) >>= throwE . Returned
        pure ()
  fn_benchmark
