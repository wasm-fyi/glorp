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
  data_sequence <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  data_payload <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  data_keyDeletion <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  data_rangeStart <- newArray (0, 96) 0 :: IO (IOUArray Int Int)
  data_rangeEnd <- newArray (0, 96) 0 :: IO (IOUArray Int Int)
  data_rangeSequence <- newArray (0, 96) 0 :: IO (IOUArray Int Int)
  data_active <- newArray (0, 96) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 18) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (59 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_sequence)
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_payload)
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_keyDeletion)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (3590 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (301 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (23 :: Int))) (pure (69 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (37 :: Int)))) (pure (1536 :: Int))) >>= writeArray scratch 4
                liftIO $ (liftA2 (+) (liftA2 (+) (pure (1 :: Int)) (liftA2 (*) (readArray scratch 3) (pure (3 :: Int)))) (liftA2 rem (liftA2 (+) (readArray scratch 3) (readArray scratch 1)) (pure (3 :: Int)))) >>= writeArray scratch 5
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (liftA2 (+) (readArray scratch 3) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (11 :: Int))) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 5) >>= uncurry (writeArray data_keyDeletion)
                  pure ()) (do
                  liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 5) >>= uncurry (writeArray data_sequence)
                  liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (97 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (43 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (71 :: Int)))) (pure (65521 :: Int))) >>= uncurry (writeArray data_payload)
                  pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (97 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (47 :: Int))) (liftA2 (*) (liftA2 (*) (readArray scratch 6) (readArray scratch 6)) (pure (19 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (1536 :: Int))) >>= writeArray scratch 7
                liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (173 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (87 :: Int)))) >>= writeArray scratch 8
                liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (113 :: Int)) (readArray scratch 6)) (liftA2 (*) (pure (791 :: Int)) (readArray scratch 1))) (pure (10719 :: Int)))) >>= writeArray scratch 9
                liftIO $ (readArray scratch 6) >>= writeArray scratch 10
                whileIO (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 10) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray data_rangeStart)) (readArray scratch 7))))) (pure ()) $ do
                  liftIO $ liftA2 (,) (readArray scratch 10) (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray data_rangeStart)) >>= uncurry (writeArray data_rangeStart)
                  liftIO $ liftA2 (,) (readArray scratch 10) (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray data_rangeEnd)) >>= uncurry (writeArray data_rangeEnd)
                  liftIO $ liftA2 (,) (readArray scratch 10) (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray data_rangeSequence)) >>= uncurry (writeArray data_rangeSequence)
                  liftIO $ (fmap (+ (-1)) (readArray scratch 10)) >>= writeArray scratch 10
                  pure ()
                liftIO $ liftA2 (,) (readArray scratch 10) (readArray scratch 7) >>= uncurry (writeArray data_rangeStart)
                liftIO $ liftA2 (,) (readArray scratch 10) (readArray scratch 8) >>= uncurry (writeArray data_rangeEnd)
                liftIO $ liftA2 (,) (readArray scratch 10) (readArray scratch 9) >>= uncurry (writeArray data_rangeSequence)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                pure ()) (do
                whileIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (pure (97 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<=) a b)) (((readArray scratch 11) >>= readArray data_rangeStart)) (readArray scratch 14))))) (pure ()) $ do
                  liftIO $ liftA2 (,) (readArray scratch 12) (readArray scratch 11) >>= uncurry (writeArray data_active)
                  liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                  liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                  pure ()
                liftIO $ (((readArray scratch 14) >>= readArray data_keyDeletion)) >>= writeArray scratch 15
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 17) (readArray scratch 12)) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 17)) >>= writeArray scratch 17
                    pure ()) (do
                    liftIO $ (((readArray scratch 17) >>= readArray data_active)) >>= writeArray scratch 18
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (((readArray scratch 18) >>= readArray data_rangeEnd))) (do
                      liftIO $ liftA2 (,) (readArray scratch 16) (readArray scratch 18) >>= uncurry (writeArray data_active)
                      liftIO $ (fmap (+ (1)) (readArray scratch 16)) >>= writeArray scratch 16
                      ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 18) >>= readArray data_rangeSequence)) (readArray scratch 15)) (do
                        liftIO $ (((readArray scratch 18) >>= readArray data_rangeSequence)) >>= writeArray scratch 15
                        pure ()) (do
                        pure ())
                      pure ()) (do
                      pure ())
                    pure ())
                liftIO $ (readArray scratch 16) >>= writeArray scratch 12
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 14) >>= readArray data_sequence)) (readArray scratch 15)) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 14) (pure (23 :: Int)))) (((readArray scratch 14) >>= readArray data_payload))) (((readArray scratch 14) >>= readArray data_sequence))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                  pure ()) (do
                  pure ())
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 13)) (pure (16777213 :: Int))) >>= writeArray scratch 0
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
