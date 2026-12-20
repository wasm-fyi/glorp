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
  data_midi <- newArray (0, 1791) 0 :: IO (IOUArray Int Int)
  data_begin <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 20) 0 :: IO (IOUArray Int Int)
  let fn_encode arg_track = answer $ do
        liftIO (writeArray scratch 0 arg_track)
        liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (77 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (1 :: Int)) (pure (84 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (2 :: Int)) (pure (104 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (3 :: Int)) (pure (100 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (4 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (5 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (6 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (7 :: Int)) (pure (6 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (8 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (9 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (10 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (11 :: Int)) (pure (1 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (12 :: Int)) (pure (1 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (13 :: Int)) (pure (224 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (14 :: Int)) (pure (77 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (15 :: Int)) (pure (84 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (16 :: Int)) (pure (114 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (17 :: Int)) (pure (107 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ (pure (22 :: Int)) >>= writeArray scratch 1
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (312 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
            pure ()) (do
            liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (41 :: Int)) (readArray scratch 3)) (liftA2 (*) (pure (27 :: Int)) (readArray scratch 0))) (liftA2 (*) (pure (13 :: Int)) (liftA2 quot (readArray scratch 3) (pure (17 :: Int))))) (pure (183 :: Int)))) >>= writeArray scratch 4
            ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 4) (pure (128 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 1) (liftA2 (+) (pure (128 :: Int)) (liftA2 quot (readArray scratch 4) (pure (128 :: Int)))) >>= uncurry (writeArray data_midi)
              liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 1) (liftA2 rem (readArray scratch 4) (pure (128 :: Int))) >>= uncurry (writeArray data_midi)
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (liftA2 (+) (readArray scratch 3) (liftA2 quot (readArray scratch 3) (pure (13 :: Int)))) (readArray scratch 0)) (pure (9 :: Int))) (pure (6 :: Int))) >>= \test -> if test /= 0 then (pure (144 :: Int)) else (pure (128 :: Int)))) >>= writeArray scratch 5
            ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (readArray scratch 5) (readArray scratch 2)) (do
              liftIO $ liftA2 (,) (readArray scratch 1) (readArray scratch 5) >>= uncurry (writeArray data_midi)
              liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
              liftIO $ (readArray scratch 5) >>= writeArray scratch 2
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 1) (liftA2 (+) (pure (36 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 3)) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (7 :: Int))) (pure (7 :: Int)))) (liftA2 (*) (pure (19 :: Int)) (readArray scratch 0))) (pure (51 :: Int)))) >>= uncurry (writeArray data_midi)
            liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 5) (pure (144 :: Int))) >>= \test -> if test /= 0 then (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 3)) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 0))) (pure (120 :: Int)))) else (pure (0 :: Int)))) >>= uncurry (writeArray data_midi)
            liftIO $ (liftA2 (+) (readArray scratch 1) (pure (2 :: Int))) >>= writeArray scratch 1
            pure ())
        liftIO $ liftA2 (,) (readArray scratch 1) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) (pure (255 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 1) (pure (2 :: Int))) (pure (47 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 1) (pure (3 :: Int))) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ (liftA2 (+) (readArray scratch 1) (pure (4 :: Int))) >>= writeArray scratch 1
        liftIO $ liftA2 (,) (pure (18 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (19 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (20 :: Int)) (liftA2 quot (liftA2 (-) (readArray scratch 1) (pure (22 :: Int))) (pure (256 :: Int))) >>= uncurry (writeArray data_midi)
        liftIO $ liftA2 (,) (pure (21 :: Int)) (liftA2 rem (liftA2 (-) (readArray scratch 1) (pure (22 :: Int))) (pure (256 :: Int))) >>= uncurry (writeArray data_midi)
        liftIO (readArray scratch 1) >>= throwE . Returned
        pure ()
      fn_measure arg_length arg_seed = answer $ do
        liftIO (writeArray scratch 6 arg_length)
        liftIO (writeArray scratch 7 arg_seed)
        ifIO (((((((liftA2 (\a b -> fromEnum ((/=) a b)) (((pure (0 :: Int)) >>= readArray data_midi)) (pure (77 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((/=) a b)) (((pure (1 :: Int)) >>= readArray data_midi)) (pure (84 :: Int)))))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((/=) a b)) (((pure (2 :: Int)) >>= readArray data_midi)) (pure (104 :: Int)))))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((/=) a b)) (((pure (3 :: Int)) >>= readArray data_midi)) (pure (100 :: Int)))))) (do
          liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
          pure ()) (do
          pure ())
        ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (liftA2 (+) (liftA2 (*) (((pure (20 :: Int)) >>= readArray data_midi)) (pure (256 :: Int))) (((pure (21 :: Int)) >>= readArray data_midi))) (liftA2 (-) (readArray scratch 6) (pure (22 :: Int)))) (do
          liftIO (fmap negate (pure (1 :: Int))) >>= throwE . Returned
          pure ()) (do
          pure ())
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (128 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 8) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray data_begin)
            pure ())
        liftIO $ (pure (22 :: Int)) >>= writeArray scratch 9
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
        liftIO $ (readArray scratch 7) >>= writeArray scratch 14
        whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (readArray scratch 6)) (pure ()) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
          whileIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (readArray scratch 6)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>=) a b)) (((readArray scratch 9) >>= readArray data_midi)) (pure (128 :: Int)))))) (pure ()) $ do
            liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 15) (pure (128 :: Int))) (liftA2 rem (((readArray scratch 9) >>= readArray data_midi)) (pure (128 :: Int)))) >>= writeArray scratch 15
            liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
            pure ()
          liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 15) (pure (128 :: Int))) (liftA2 rem (((readArray scratch 9) >>= readArray data_midi)) (pure (128 :: Int)))) >>= writeArray scratch 15
          liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
          liftIO $ (liftA2 (+) (readArray scratch 10) (readArray scratch 15)) >>= writeArray scratch 10
          ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 9) >>= readArray data_midi)) (pure (255 :: Int))) (do
            throwE BreakFlow
            pure ()) (do
            pure ())
          ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (((readArray scratch 9) >>= readArray data_midi)) (pure (128 :: Int))) (do
            liftIO $ (((readArray scratch 9) >>= readArray data_midi)) >>= writeArray scratch 13
            liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
            pure ()) (do
            pure ())
          liftIO $ (((readArray scratch 9) >>= readArray data_midi)) >>= writeArray scratch 16
          liftIO $ (((liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= readArray data_midi)) >>= writeArray scratch 17
          liftIO $ (liftA2 (+) (readArray scratch 9) (pure (2 :: Int))) >>= writeArray scratch 9
          ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (((readArray scratch 16) >>= readArray data_begin)) (pure (0 :: Int))) (do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 14)) (liftA2 (*) (pure (3 :: Int)) (liftA2 (-) (readArray scratch 10) (((readArray scratch 16) >>= readArray data_begin))))) (readArray scratch 16)) (pure (16777213 :: Int))) >>= writeArray scratch 14
            liftIO $ liftA2 (,) (readArray scratch 16) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray data_begin)
            liftIO $ (fmap (+ (-1)) (readArray scratch 11)) >>= writeArray scratch 11
            pure ()) (do
            pure ())
          ifIO (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 13) (pure (144 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 17) (pure (0 :: Int)))))) (do
            liftIO $ liftA2 (,) (readArray scratch 16) (readArray scratch 10) >>= uncurry (writeArray data_begin)
            liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
            ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 11) (readArray scratch 12)) (do
              liftIO $ (readArray scratch 11) >>= writeArray scratch 12
              pure ()) (do
              pure ())
            pure ()) (do
            pure ())
          pure ()
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 18
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 18) (pure (128 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 18)) >>= writeArray scratch 18
            pure ()) (do
            ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (((readArray scratch 18) >>= readArray data_begin)) (pure (0 :: Int))) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 14)) (liftA2 (*) (pure (3 :: Int)) (liftA2 (-) (readArray scratch 10) (((readArray scratch 18) >>= readArray data_begin))))) (readArray scratch 18)) (pure (16777213 :: Int))) >>= writeArray scratch 14
              pure ()) (do
              pure ())
            pure ())
        liftIO (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 14)) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 12))) (readArray scratch 6)) (readArray scratch 10)) (pure (16777213 :: Int))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 19
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 20
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 20) (pure (95 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 20)) >>= writeArray scratch 20
            pure ()) (do
            liftIO $ (((((readArray scratch 20) >>= \arg_0 -> fn_encode arg_0)) >>= \arg_0 -> (readArray scratch 19) >>= \arg_1 -> fn_measure arg_0 arg_1)) >>= writeArray scratch 19
            pure ())
        liftIO (readArray scratch 19) >>= throwE . Returned
        pure ()
  fn_benchmark
