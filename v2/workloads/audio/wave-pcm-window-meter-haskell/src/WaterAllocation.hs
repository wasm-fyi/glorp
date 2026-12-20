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
  data_wave <- newArray (0, 2799) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 58) 0 :: IO (IOUArray Int Int)
  let fn_eightBits arg_pos arg_a arg_b arg_c arg_d = answer $ do
        liftIO (writeArray scratch 0 arg_pos)
        liftIO (writeArray scratch 1 arg_a)
        liftIO (writeArray scratch 2 arg_b)
        liftIO (writeArray scratch 3 arg_c)
        liftIO (writeArray scratch 4 arg_d)
        liftIO $ liftA2 (,) (readArray scratch 0) (readArray scratch 1) >>= uncurry (writeArray data_wave)
        liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 0) (pure (1 :: Int))) (readArray scratch 2) >>= uncurry (writeArray data_wave)
        liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 0) (pure (2 :: Int))) (readArray scratch 3) >>= uncurry (writeArray data_wave)
        liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 0) (pure (3 :: Int))) (readArray scratch 4) >>= uncurry (writeArray data_wave)
        pure ()
      fn_tagAt arg_pos arg_a arg_b arg_c arg_d = answer $ do
        liftIO (writeArray scratch 5 arg_pos)
        liftIO (writeArray scratch 6 arg_a)
        liftIO (writeArray scratch 7 arg_b)
        liftIO (writeArray scratch 8 arg_c)
        liftIO (writeArray scratch 9 arg_d)
        liftIO (((((((liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 5) >>= readArray data_wave)) (readArray scratch 6)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (((liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= readArray data_wave)) (readArray scratch 7))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (((liftA2 (+) (readArray scratch 5) (pure (2 :: Int))) >>= readArray data_wave)) (readArray scratch 8))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (((liftA2 (+) (readArray scratch 5) (pure (3 :: Int))) >>= readArray data_wave)) (readArray scratch 9))))) >>= throwE . Returned
        pure ()
      fn_write16 arg_pos arg_value = answer $ do
        liftIO (writeArray scratch 10 arg_pos)
        liftIO (writeArray scratch 11 arg_value)
        liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (pure (0 :: Int))) >>= \test -> if test /= 0 then (liftA2 (+) (readArray scratch 11) (pure (65536 :: Int))) else (readArray scratch 11))) >>= writeArray scratch 12
        liftIO $ liftA2 (,) (readArray scratch 10) (liftA2 rem (readArray scratch 12) (pure (256 :: Int))) >>= uncurry (writeArray data_wave)
        liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 10) (pure (1 :: Int))) (liftA2 quot (readArray scratch 12) (pure (256 :: Int))) >>= uncurry (writeArray data_wave)
        pure ()
      fn_write32 arg_pos arg_value = answer $ do
        liftIO (writeArray scratch 13 arg_pos)
        liftIO (writeArray scratch 14 arg_value)
        void . liftIO $ ((readArray scratch 13) >>= \arg_0 -> (liftA2 rem (readArray scratch 14) (pure (65536 :: Int))) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((liftA2 (+) (readArray scratch 13) (pure (2 :: Int))) >>= \arg_0 -> (liftA2 quot (readArray scratch 14) (pure (65536 :: Int))) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        pure ()
      fn_read16 arg_pos = answer $ do
        liftIO (writeArray scratch 15 arg_pos)
        liftIO (liftA2 (+) (((readArray scratch 15) >>= readArray data_wave)) (liftA2 (*) (pure (256 :: Int)) (((liftA2 (+) (readArray scratch 15) (pure (1 :: Int))) >>= readArray data_wave)))) >>= throwE . Returned
        pure ()
      fn_read32 arg_pos = answer $ do
        liftIO (writeArray scratch 16 arg_pos)
        liftIO (liftA2 (+) (((readArray scratch 16) >>= \arg_0 -> fn_read16 arg_0)) (liftA2 (*) (pure (65536 :: Int)) (((liftA2 (+) (readArray scratch 16) (pure (2 :: Int))) >>= \arg_0 -> fn_read16 arg_0)))) >>= throwE . Returned
        pure ()
      fn_encode arg_frames arg_padding arg_clip = answer $ do
        liftIO (writeArray scratch 17 arg_frames)
        liftIO (writeArray scratch 18 arg_padding)
        liftIO (writeArray scratch 19 arg_clip)
        void . liftIO $ ((pure (0 :: Int)) >>= \arg_0 -> (pure (82 :: Int)) >>= \arg_1 -> (pure (73 :: Int)) >>= \arg_2 -> (pure (70 :: Int)) >>= \arg_3 -> (pure (70 :: Int)) >>= \arg_4 -> fn_eightBits arg_0 arg_1 arg_2 arg_3 arg_4)
        void . liftIO $ ((pure (8 :: Int)) >>= \arg_0 -> (pure (87 :: Int)) >>= \arg_1 -> (pure (65 :: Int)) >>= \arg_2 -> (pure (86 :: Int)) >>= \arg_3 -> (pure (69 :: Int)) >>= \arg_4 -> fn_eightBits arg_0 arg_1 arg_2 arg_3 arg_4)
        void . liftIO $ ((pure (12 :: Int)) >>= \arg_0 -> (pure (102 :: Int)) >>= \arg_1 -> (pure (109 :: Int)) >>= \arg_2 -> (pure (116 :: Int)) >>= \arg_3 -> (pure (32 :: Int)) >>= \arg_4 -> fn_eightBits arg_0 arg_1 arg_2 arg_3 arg_4)
        void . liftIO $ ((pure (16 :: Int)) >>= \arg_0 -> (pure (16 :: Int)) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        void . liftIO $ ((pure (20 :: Int)) >>= \arg_0 -> (pure (1 :: Int)) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((pure (22 :: Int)) >>= \arg_0 -> (pure (2 :: Int)) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((pure (24 :: Int)) >>= \arg_0 -> (pure (48000 :: Int)) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        void . liftIO $ ((pure (28 :: Int)) >>= \arg_0 -> (pure (192000 :: Int)) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        void . liftIO $ ((pure (32 :: Int)) >>= \arg_0 -> (pure (4 :: Int)) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((pure (34 :: Int)) >>= \arg_0 -> (pure (16 :: Int)) >>= \arg_1 -> fn_write16 arg_0 arg_1)
        void . liftIO $ ((pure (36 :: Int)) >>= \arg_0 -> (pure (74 :: Int)) >>= \arg_1 -> (pure (85 :: Int)) >>= \arg_2 -> (pure (78 :: Int)) >>= \arg_3 -> (pure (75 :: Int)) >>= \arg_4 -> fn_eightBits arg_0 arg_1 arg_2 arg_3 arg_4)
        void . liftIO $ ((pure (40 :: Int)) >>= \arg_0 -> (readArray scratch 18) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        liftIO $ (liftA2 (+) (liftA2 (+) (pure (44 :: Int)) (readArray scratch 18)) (liftA2 rem (readArray scratch 18) (pure (2 :: Int)))) >>= writeArray scratch 20
        void . liftIO $ ((readArray scratch 20) >>= \arg_0 -> (pure (100 :: Int)) >>= \arg_1 -> (pure (97 :: Int)) >>= \arg_2 -> (pure (116 :: Int)) >>= \arg_3 -> (pure (97 :: Int)) >>= \arg_4 -> fn_eightBits arg_0 arg_1 arg_2 arg_3 arg_4)
        void . liftIO $ ((liftA2 (+) (readArray scratch 20) (pure (4 :: Int))) >>= \arg_0 -> (liftA2 (*) (readArray scratch 17) (pure (4 :: Int))) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 21
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 21) (readArray scratch 17)) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 21)) >>= writeArray scratch 21
            pure ()) (do
            liftIO $ (liftA2 (*) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 21) (pure (137 :: Int))) (liftA2 (*) (readArray scratch 19) (pure (91 :: Int)))) (pure (17001 :: Int))) (pure (8500 :: Int))) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 quot (readArray scratch 21) (pure (101 :: Int))) (pure (3 :: Int))))) >>= writeArray scratch 22
            liftIO $ (liftA2 (*) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 21) (pure (77 :: Int))) (liftA2 (*) (readArray scratch 19) (pure (47 :: Int)))) (pure (15001 :: Int))) (pure (7500 :: Int))) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 quot (readArray scratch 21) (pure (157 :: Int))) (pure (4 :: Int))))) >>= writeArray scratch 23
            liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 20) (pure (8 :: Int))) (liftA2 (*) (pure (4 :: Int)) (readArray scratch 21))) >>= writeArray scratch 24
            void . liftIO $ ((readArray scratch 24) >>= \arg_0 -> (readArray scratch 22) >>= \arg_1 -> fn_write16 arg_0 arg_1)
            void . liftIO $ ((liftA2 (+) (readArray scratch 24) (pure (2 :: Int))) >>= \arg_0 -> (readArray scratch 23) >>= \arg_1 -> fn_write16 arg_0 arg_1)
            pure ())
        liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 20) (pure (8 :: Int))) (liftA2 (*) (readArray scratch 17) (pure (4 :: Int)))) >>= writeArray scratch 25
        void . liftIO $ ((pure (4 :: Int)) >>= \arg_0 -> (liftA2 (-) (readArray scratch 25) (pure (8 :: Int))) >>= \arg_1 -> fn_write32 arg_0 arg_1)
        liftIO (readArray scratch 25) >>= throwE . Returned
        pure ()
      fn_squareCross arg_magnitude = answer $ do
        liftIO (writeArray scratch 26 arg_magnitude)
        liftIO $ (liftA2 rem (readArray scratch 26) (pure (256 :: Int))) >>= writeArray scratch 27
        liftIO (liftA2 (+) (liftA2 (*) (liftA2 (*) (pure (512 :: Int)) (liftA2 quot (readArray scratch 26) (pure (256 :: Int)))) (readArray scratch 27)) (liftA2 (*) (readArray scratch 27) (readArray scratch 27))) >>= throwE . Returned
        pure ()
      fn_rmsFloor arg_sumHigh arg_sumLow arg_count = answer $ do
        liftIO (writeArray scratch 28 arg_sumHigh)
        liftIO (writeArray scratch 29 arg_sumLow)
        liftIO (writeArray scratch 30 arg_count)
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 31
        liftIO $ (pure (32768 :: Int)) >>= writeArray scratch 32
        whileIO (liftA2 (\a b -> fromEnum ((>) a b)) (liftA2 (-) (readArray scratch 32) (readArray scratch 31)) (pure (1 :: Int))) (pure ()) $ do
          liftIO $ (liftA2 quot (liftA2 (+) (readArray scratch 31) (readArray scratch 32)) (pure (2 :: Int))) >>= writeArray scratch 33
          liftIO $ (liftA2 quot (readArray scratch 33) (pure (256 :: Int))) >>= writeArray scratch 34
          liftIO $ (((readArray scratch 33) >>= \arg_0 -> fn_squareCross arg_0)) >>= writeArray scratch 35
          liftIO $ (liftA2 (*) (liftA2 rem (readArray scratch 35) (pure (32768 :: Int))) (readArray scratch 30)) >>= writeArray scratch 36
          liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 (+) (liftA2 (*) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 34)) (readArray scratch 34)) (liftA2 quot (readArray scratch 35) (pure (32768 :: Int)))) (readArray scratch 30)) (liftA2 quot (readArray scratch 36) (pure (32768 :: Int)))) >>= writeArray scratch 37
          ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 37) (readArray scratch 28)) >>= \value -> if value /= 0 then pure 1 else (fmap signum (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 37) (readArray scratch 28)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<=) a b)) (liftA2 rem (readArray scratch 36) (pure (32768 :: Int))) (readArray scratch 29)))))))) (do
            liftIO $ (readArray scratch 33) >>= writeArray scratch 31
            pure ()) (do
            liftIO $ (readArray scratch 33) >>= writeArray scratch 32
            pure ())
          pure ()
        liftIO (readArray scratch 31) >>= throwE . Returned
        pure ()
      fn_meter arg_size arg_seed = answer $ do
        liftIO (writeArray scratch 38 arg_size)
        liftIO (writeArray scratch 39 arg_seed)
        ifIO (((fmap (\value -> fromEnum (value == 0)) (((pure (0 :: Int)) >>= \arg_0 -> (pure (82 :: Int)) >>= \arg_1 -> (pure (73 :: Int)) >>= \arg_2 -> (pure (70 :: Int)) >>= \arg_3 -> (pure (70 :: Int)) >>= \arg_4 -> fn_tagAt arg_0 arg_1 arg_2 arg_3 arg_4))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (fmap (\value -> fromEnum (value == 0)) (((pure (8 :: Int)) >>= \arg_0 -> (pure (87 :: Int)) >>= \arg_1 -> (pure (65 :: Int)) >>= \arg_2 -> (pure (86 :: Int)) >>= \arg_3 -> (pure (69 :: Int)) >>= \arg_4 -> fn_tagAt arg_0 arg_1 arg_2 arg_3 arg_4)))))) (do
          liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
          pure ()) (do
          pure ())
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 40
        liftIO $ (pure (12 :: Int)) >>= writeArray scratch 41
        liftIO $ (readArray scratch 39) >>= writeArray scratch 42
        whileIO (liftA2 (\a b -> fromEnum ((<=) a b)) (liftA2 (+) (readArray scratch 41) (pure (8 :: Int))) (readArray scratch 38)) (pure ()) $ do
          liftIO $ (readArray scratch 41) >>= writeArray scratch 43
          liftIO $ (((liftA2 (+) (readArray scratch 43) (pure (4 :: Int))) >>= \arg_0 -> fn_read32 arg_0)) >>= writeArray scratch 44
          ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 44) (liftA2 (-) (liftA2 (-) (readArray scratch 38) (readArray scratch 41)) (pure (8 :: Int)))) (do
            liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
            pure ()) (do
            pure ())
          liftIO $ (liftA2 (+) (readArray scratch 41) (pure (8 :: Int))) >>= writeArray scratch 41
          ifIO (((readArray scratch 43) >>= \arg_0 -> (pure (102 :: Int)) >>= \arg_1 -> (pure (109 :: Int)) >>= \arg_2 -> (pure (116 :: Int)) >>= \arg_3 -> (pure (32 :: Int)) >>= \arg_4 -> fn_tagAt arg_0 arg_1 arg_2 arg_3 arg_4)) (do
            liftIO $ (((liftA2 (+) (readArray scratch 41) (pure (2 :: Int))) >>= \arg_0 -> fn_read16 arg_0)) >>= writeArray scratch 40
            ifIO (((liftA2 (\a b -> fromEnum ((/=) a b)) (readArray scratch 40) (pure (2 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((/=) a b)) (((liftA2 (+) (readArray scratch 41) (pure (14 :: Int))) >>= \arg_0 -> fn_read16 arg_0)) (pure (16 :: Int)))))) (do
              liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
              pure ()) (do
              pure ())
            pure ()) (do
            ifIO (((((readArray scratch 43) >>= \arg_0 -> (pure (100 :: Int)) >>= \arg_1 -> (pure (97 :: Int)) >>= \arg_2 -> (pure (116 :: Int)) >>= \arg_3 -> (pure (97 :: Int)) >>= \arg_4 -> fn_tagAt arg_0 arg_1 arg_2 arg_3 arg_4)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 40) (pure (2 :: Int)))))) (do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 45
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 46
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 47
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 48
              liftIO $ (liftA2 quot (readArray scratch 44) (pure (2 :: Int))) >>= writeArray scratch 49
              do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 50
                whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 50) (readArray scratch 49)) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 50)) >>= writeArray scratch 50
                  pure ()) (do
                  liftIO $ (((liftA2 (+) (readArray scratch 41) (liftA2 (*) (readArray scratch 50) (pure (2 :: Int)))) >>= \arg_0 -> fn_read16 arg_0)) >>= writeArray scratch 51
                  liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 51) (pure (32767 :: Int))) >>= \test -> if test /= 0 then (liftA2 (-) (pure (65536 :: Int)) (readArray scratch 51)) else (readArray scratch 51))) >>= writeArray scratch 52
                  liftIO $ (liftA2 quot (readArray scratch 52) (pure (256 :: Int))) >>= writeArray scratch 53
                  liftIO $ (((readArray scratch 52) >>= \arg_0 -> fn_squareCross arg_0)) >>= writeArray scratch 54
                  liftIO $ (liftA2 (+) (readArray scratch 45) (liftA2 rem (readArray scratch 54) (pure (32768 :: Int)))) >>= writeArray scratch 45
                  liftIO $ (liftA2 (+) (readArray scratch 46) (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 53)) (readArray scratch 53)) (liftA2 quot (readArray scratch 54) (pure (32768 :: Int)))) (liftA2 quot (readArray scratch 45) (pure (32768 :: Int))))) >>= writeArray scratch 46
                  liftIO $ (liftA2 rem (readArray scratch 45) (pure (32768 :: Int))) >>= writeArray scratch 45
                  liftIO $ (fmap (+ (1)) (readArray scratch 47)) >>= writeArray scratch 47
                  ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 52) (readArray scratch 48)) (do
                    liftIO $ (readArray scratch 52) >>= writeArray scratch 48
                    pure ()) (do
                    pure ())
                  ifIO (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 47) (pure (128 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 (+) (readArray scratch 50) (pure (1 :: Int))) (readArray scratch 49))))) (do
                    liftIO $ (((readArray scratch 46) >>= \arg_0 -> (readArray scratch 45) >>= \arg_1 -> (readArray scratch 47) >>= \arg_2 -> fn_rmsFloor arg_0 arg_1 arg_2)) >>= writeArray scratch 55
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 42)) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 55))) (readArray scratch 48)) (readArray scratch 47)) (pure (16777213 :: Int))) >>= writeArray scratch 42
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 46
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 45
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 47
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 48
                    pure ()) (do
                    pure ())
                  pure ())
              pure ()) (do
              pure ())
            pure ())
          liftIO $ (liftA2 (+) (readArray scratch 41) (liftA2 (+) (readArray scratch 44) (liftA2 rem (readArray scratch 44) (pure (2 :: Int))))) >>= writeArray scratch 41
          pure ()
        liftIO (readArray scratch 42) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 56
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 57
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 57) (pure (69 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 57)) >>= writeArray scratch 57
            pure ()) (do
            liftIO $ (((liftA2 (+) (pure (250 :: Int)) (liftA2 rem (liftA2 (*) (pure (13 :: Int)) (readArray scratch 57)) (pure (401 :: Int)))) >>= \arg_0 -> (liftA2 rem (liftA2 (*) (pure (7 :: Int)) (readArray scratch 57)) (pure (21 :: Int))) >>= \arg_1 -> (readArray scratch 57) >>= \arg_2 -> fn_encode arg_0 arg_1 arg_2)) >>= writeArray scratch 58
            liftIO $ (((readArray scratch 58) >>= \arg_0 -> (readArray scratch 56) >>= \arg_1 -> fn_meter arg_0 arg_1)) >>= writeArray scratch 56
            pure ())
        liftIO (readArray scratch 56) >>= throwE . Returned
        pure ()
  fn_benchmark
