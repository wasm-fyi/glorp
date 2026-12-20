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
  data_bitmap <- newArray (0, 11999) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 36) 0 :: IO (IOUArray Int Int)
  let fn_write16 arg_pos arg_value = answer $ do
        liftIO (writeArray scratch 0 arg_pos)
        liftIO (writeArray scratch 1 arg_value)
        liftIO $ liftA2 (,) (readArray scratch 0) (liftA2 rem (readArray scratch 1) (pure (256 :: Int))) >>= uncurry (writeArray data_bitmap)
        liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 0) (pure (1 :: Int))) (liftA2 quot (readArray scratch 1) (pure (256 :: Int))) >>= uncurry (writeArray data_bitmap)
        pure ()
      fn_write32 arg_pos arg_value = answer $ do
        liftIO (writeArray scratch 2 arg_pos)
        liftIO (writeArray scratch 3 arg_value)
        liftIO $ (liftA2 rem (readArray scratch 3) (pure (65536 :: Int))) >>= writeArray scratch 4
        ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (0 :: Int))) (do
          liftIO $ (liftA2 (+) (readArray scratch 4) (pure (65536 :: Int))) >>= writeArray scratch 4
          pure ()) (do
          pure ())
        liftIO $ (liftA2 quot (liftA2 (-) (readArray scratch 3) (readArray scratch 4)) (pure (65536 :: Int))) >>= writeArray scratch 5
        ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (0 :: Int))) (do
          liftIO $ (liftA2 (+) (readArray scratch 5) (pure (65536 :: Int))) >>= writeArray scratch 5
          pure ()) (do
          pure ())
        void . liftIO $ ((readArray scratch 2) >>= \arg_0 -> (readArray scratch 4) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((liftA2 (+) (readArray scratch 2) (pure (2 :: Int))) >>= \arg_0 -> (readArray scratch 5) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        pure ()
      fn_read16 arg_pos = answer $ do
        liftIO (writeArray scratch 6 arg_pos)
        liftIO (liftA2 (+) (((readArray scratch 6) >>= readArray data_bitmap)) (liftA2 (*) (pure (256 :: Int)) (((liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= readArray data_bitmap)))) >>= throwE . Returned
        pure ()
      fn_read32 arg_pos = answer $ do
        liftIO (writeArray scratch 7 arg_pos)
        liftIO $ (((liftA2 (+) (readArray scratch 7) (pure (2 :: Int))) >>= \arg_0 -> fn_read16 arg_0)) >>= writeArray scratch 8
        ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 8) (pure (32767 :: Int))) (do
          liftIO $ (liftA2 (-) (readArray scratch 8) (pure (65536 :: Int))) >>= writeArray scratch 8
          pure ()) (do
          pure ())
        liftIO (liftA2 (+) (((readArray scratch 7) >>= \arg_0 -> fn_read16 arg_0)) (liftA2 (*) (pure (65536 :: Int)) (readArray scratch 8))) >>= throwE . Returned
        pure ()
      fn_encode arg_width arg_height arg_scene = answer $ do
        liftIO (writeArray scratch 9 arg_width)
        liftIO (writeArray scratch 10 arg_height)
        liftIO (writeArray scratch 11 arg_scene)
        liftIO $ (liftA2 (*) (liftA2 quot (liftA2 (+) (readArray scratch 9) (pure (3 :: Int))) (pure (4 :: Int))) (pure (4 :: Int))) >>= writeArray scratch 12
        liftIO $ (pure (310 :: Int)) >>= writeArray scratch 13
        void . liftIO $ ((pure (0 :: Int)) >>= \arg_0 -> (pure (19778 :: Int)) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((pure (2 :: Int)) >>= \arg_0 -> (liftA2 (+) (readArray scratch 13) (liftA2 (*) (readArray scratch 12) (readArray scratch 10))) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        void . liftIO $ ((pure (10 :: Int)) >>= \arg_0 -> (readArray scratch 13) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        void . liftIO $ ((pure (14 :: Int)) >>= \arg_0 -> (pure (40 :: Int)) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        void . liftIO $ ((pure (18 :: Int)) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        liftIO $ (((liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 11) (pure (2 :: Int))) (pure (0 :: Int))) >>= \test -> if test /= 0 then (fmap negate (readArray scratch 10)) else (readArray scratch 10))) >>= writeArray scratch 14
        void . liftIO $ ((pure (22 :: Int)) >>= \arg_0 -> (readArray scratch 14) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        void . liftIO $ ((pure (26 :: Int)) >>= \arg_0 -> (pure (1 :: Int)) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((pure (28 :: Int)) >>= \arg_0 -> (pure (8 :: Int)) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((pure (46 :: Int)) >>= \arg_0 -> (pure (64 :: Int)) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 15) (pure (64 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 15)) >>= writeArray scratch 15
            pure ()) (do
            liftIO $ (liftA2 (+) (pure (54 :: Int)) (liftA2 (*) (pure (4 :: Int)) (readArray scratch 15))) >>= writeArray scratch 16
            liftIO $ liftA2 (,) (readArray scratch 16) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 15) (pure (23 :: Int))) (liftA2 (*) (readArray scratch 11) (pure (17 :: Int)))) (pure (256 :: Int))) >>= uncurry (writeArray data_bitmap)
            liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 16) (pure (1 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 15) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 11) (pure (11 :: Int)))) (pure (256 :: Int))) >>= uncurry (writeArray data_bitmap)
            liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 16) (pure (2 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 15) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 11) (pure (7 :: Int)))) (pure (256 :: Int))) >>= uncurry (writeArray data_bitmap)
            pure ())
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 17) (readArray scratch 10)) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 17)) >>= writeArray scratch 17
            pure ()) (do
            liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (pure (0 :: Int))) >>= \test -> if test /= 0 then (readArray scratch 17) else (liftA2 (-) (liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) (readArray scratch 17)))) >>= writeArray scratch 18
            liftIO $ (liftA2 (+) (readArray scratch 13) (liftA2 (*) (readArray scratch 12) (readArray scratch 18))) >>= writeArray scratch 19
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 20
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 20) (readArray scratch 9)) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 20)) >>= writeArray scratch 20
                pure ()) (do
                liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 19) (readArray scratch 20)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 20) (pure (7 :: Int))) (pure (13 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 17) (pure (5 :: Int))) (pure (19 :: Int)))) (liftA2 (*) (readArray scratch 20) (readArray scratch 17))) (liftA2 (*) (pure (5 :: Int)) (readArray scratch 11))) (pure (64 :: Int))) >>= uncurry (writeArray data_bitmap)
                pure ())
            pure ())
        pure ()
      fn_scan arg_seed = answer $ do
        liftIO (writeArray scratch 21 arg_seed)
        ifIO (((liftA2 (\a b -> fromEnum ((/=) a b)) (((pure (0 :: Int)) >>= \arg_0 -> fn_read16 arg_0)) (pure (19778 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((/=) a b)) (((pure (28 :: Int)) >>= \arg_0 -> fn_read16 arg_0)) (pure (8 :: Int)))))) (do
          liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
          pure ()) (do
          pure ())
        liftIO $ (((pure (18 :: Int)) >>= \arg_0 -> fn_read32 arg_0)) >>= writeArray scratch 22
        liftIO $ (((pure (22 :: Int)) >>= \arg_0 -> fn_read32 arg_0)) >>= writeArray scratch 23
        liftIO $ (((pure (10 :: Int)) >>= \arg_0 -> fn_read32 arg_0)) >>= writeArray scratch 24
        liftIO $ (liftA2 (+) (pure (14 :: Int)) (((pure (14 :: Int)) >>= \arg_0 -> fn_read32 arg_0))) >>= writeArray scratch 25
        liftIO $ (liftA2 (*) (liftA2 quot (liftA2 (+) (readArray scratch 22) (pure (3 :: Int))) (pure (4 :: Int))) (pure (4 :: Int))) >>= writeArray scratch 26
        liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 23) (pure (0 :: Int))) >>= \test -> if test /= 0 then (fmap negate (readArray scratch 23)) else (readArray scratch 23))) >>= writeArray scratch 27
        liftIO $ (readArray scratch 21) >>= writeArray scratch 28
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 29
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 29) (readArray scratch 27)) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 29)) >>= writeArray scratch 29
            pure ()) (do
            liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 23) (pure (0 :: Int))) >>= \test -> if test /= 0 then (readArray scratch 29) else (liftA2 (-) (liftA2 (-) (readArray scratch 27) (pure (1 :: Int))) (readArray scratch 29)))) >>= writeArray scratch 30
            liftIO $ (liftA2 (+) (readArray scratch 24) (liftA2 (*) (readArray scratch 26) (readArray scratch 30))) >>= writeArray scratch 31
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 32
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 32) (readArray scratch 22)) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 32)) >>= writeArray scratch 32
                pure ()) (do
                liftIO $ (liftA2 (+) (readArray scratch 25) (liftA2 (*) (pure (4 :: Int)) (((liftA2 (+) (readArray scratch 31) (readArray scratch 32)) >>= readArray data_bitmap)))) >>= writeArray scratch 33
                liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (29 :: Int)) (((readArray scratch 33) >>= readArray data_bitmap))) (liftA2 (*) (pure (150 :: Int)) (((liftA2 (+) (readArray scratch 33) (pure (1 :: Int))) >>= readArray data_bitmap)))) (liftA2 (*) (pure (77 :: Int)) (((liftA2 (+) (readArray scratch 33) (pure (2 :: Int))) >>= readArray data_bitmap)))) (pure (128 :: Int))) (pure (256 :: Int))) >>= writeArray scratch 34
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 28)) (readArray scratch 34)) (liftA2 rem (liftA2 (+) (readArray scratch 32) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 29))) (pure (37 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 28
                pure ())
            pure ())
        liftIO (readArray scratch 28) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 35
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 36
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 36) (pure (47 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 36)) >>= writeArray scratch 36
            pure ()) (do
            void . liftIO $ ((liftA2 (+) (pure (29 :: Int)) (liftA2 rem (liftA2 (*) (pure (17 :: Int)) (readArray scratch 36)) (pure (91 :: Int)))) >>= \arg_0 -> (liftA2 (+) (pure (37 :: Int)) (liftA2 rem (liftA2 (*) (pure (11 :: Int)) (readArray scratch 36)) (pure (49 :: Int)))) >>= \arg_1 -> (readArray scratch 36) >>= \arg_2 -> fn_encode arg_0 arg_1 arg_2)
            liftIO $ (((readArray scratch 35) >>= \arg_0 -> fn_scan arg_0)) >>= writeArray scratch 35
            pure ())
        liftIO (readArray scratch 35) >>= throwE . Returned
        pure ()
  fn_benchmark
