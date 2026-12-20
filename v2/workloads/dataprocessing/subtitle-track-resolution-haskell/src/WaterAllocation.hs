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
  data_start <- newArray (0, 384) 0 :: IO (IOUArray Int Int)
  data_finish <- newArray (0, 384) 0 :: IO (IOUArray Int Int)
  data_rank <- newArray (0, 384) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (31 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (385 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (23 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (13 :: Int))) (liftA2 (+) (pure (19 :: Int)) (readArray scratch 1)))) (pure (2951 :: Int))) >>= uncurry (writeArray data_start)
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (+) (((readArray scratch 2) >>= readArray data_start)) (pure (12 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (111 :: Int)))) >>= uncurry (writeArray data_finish)
                liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 2) (readArray scratch 1)) (pure (4 :: Int))) >>= writeArray scratch 3
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (3 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 quot (readArray scratch 2) (pure (7 :: Int))) (readArray scratch 1)) (pure (3 :: Int)))) >>= uncurry (writeArray data_rank)
                pure ())
            liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 4
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (3100 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 6
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (385 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                    pure ()) (do
                    ifIO (((liftA2 (\a b -> fromEnum ((<=) a b)) (((readArray scratch 7) >>= readArray data_start)) (readArray scratch 5)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (((readArray scratch 7) >>= readArray data_finish)))))) (do
                      ifIO (((((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (0 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 7) >>= readArray data_rank)) (((readArray scratch 6) >>= readArray data_rank)))))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (((liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 7) >>= readArray data_rank)) (((readArray scratch 6) >>= readArray data_rank))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 7) >>= readArray data_start)) (((readArray scratch 6) >>= readArray data_start))))))))) (do
                        liftIO $ (readArray scratch 7) >>= writeArray scratch 6
                        pure ()) (do
                        pure ())
                      pure ()) (do
                      pure ())
                    pure ())
                ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (readArray scratch 6) (readArray scratch 4)) (do
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (13 :: Int)) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))))) (readArray scratch 5)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                  liftIO $ (readArray scratch 6) >>= writeArray scratch 4
                  pure ()) (do
                  pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
