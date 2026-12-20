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
  data_begin_at <- newArray (0, 36) 0 :: IO (IOUArray Int Int)
  data_end_at <- newArray (0, 36) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (551 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ (liftA2 (+) (pure (1700 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 1) (pure (17 :: Int))) (pure (41 :: Int)))) (pure (9711 :: Int)))) >>= writeArray scratch 2
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (37 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                liftIO $ (liftA2 (+) (pure (17 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (43 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (510 :: Int)))) >>= writeArray scratch 5
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (187 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (301 :: Int)))) (liftA2 (+) (readArray scratch 2) (pure (870 :: Int)))) >>= writeArray scratch 6
                liftIO $ (liftA2 (+) (readArray scratch 6) (readArray scratch 5)) >>= writeArray scratch 7
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (liftA2 (+) (readArray scratch 4) (readArray scratch 1)) (pure (13 :: Int))) (pure (1 :: Int))) (do
                  liftIO $ (liftA2 (-) (readArray scratch 2) (readArray scratch 5)) >>= writeArray scratch 6
                  liftIO $ (readArray scratch 2) >>= writeArray scratch 7
                  pure ()) (do
                  ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (liftA2 (-) (readArray scratch 4) (readArray scratch 1)) (pure (11 :: Int))) (pure (0 :: Int))) (do
                    liftIO $ (readArray scratch 2) >>= writeArray scratch 7
                    pure ()) (do
                    pure ())
                  pure ())
                ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 6) (readArray scratch 2)) (do
                  throwE ContinueFlow
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (0 :: Int))) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 7) (readArray scratch 2)) (do
                  liftIO $ (readArray scratch 2) >>= writeArray scratch 7
                  pure ()) (do
                  pure ())
                liftIO $ (readArray scratch 3) >>= writeArray scratch 8
                whileIO (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 8) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray data_begin_at)) (readArray scratch 6))))) (pure ()) $ do
                  liftIO $ liftA2 (,) (readArray scratch 8) (((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray data_begin_at)) >>= uncurry (writeArray data_begin_at)
                  liftIO $ liftA2 (,) (readArray scratch 8) (((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray data_end_at)) >>= uncurry (writeArray data_end_at)
                  liftIO $ (fmap (+ (-1)) (readArray scratch 8)) >>= writeArray scratch 8
                  pure ()
                liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 6) >>= uncurry (writeArray data_begin_at)
                liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 7) >>= uncurry (writeArray data_end_at)
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (readArray scratch 3)) (pure ()) $ do
              liftIO $ (((readArray scratch 9) >>= readArray data_begin_at)) >>= writeArray scratch 10
              liftIO $ (((readArray scratch 9) >>= readArray data_end_at)) >>= writeArray scratch 11
              liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
              whileIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (readArray scratch 3)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<=) a b)) (((readArray scratch 9) >>= readArray data_begin_at)) (readArray scratch 11))))) (pure ()) $ do
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 9) >>= readArray data_end_at)) (readArray scratch 11)) (do
                  liftIO $ (((readArray scratch 9) >>= readArray data_end_at)) >>= writeArray scratch 11
                  pure ()) (do
                  pure ())
                liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                pure ()
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (3 :: Int)) (readArray scratch 10))) (liftA2 (*) (pure (7 :: Int)) (liftA2 (-) (readArray scratch 11) (readArray scratch 10)))) (pure (16777213 :: Int))) >>= writeArray scratch 0
              pure ()
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 2)) (readArray scratch 3)) (pure (16777213 :: Int))) >>= writeArray scratch 0
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
