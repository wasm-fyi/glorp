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
  data_generation <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  data_dirty <- newArray (0, 1364) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 12) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (29 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (4096 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_generation)
                pure ())
            do
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (87 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (42 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                    pure ()) (do
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (71 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (64 :: Int))) >>= writeArray scratch 5
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (11 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (41 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (23 :: Int)))) (pure (64 :: Int))) >>= writeArray scratch 6
                    ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (64 :: Int))) (readArray scratch 5)) >>= readArray data_generation)) (readArray scratch 3)) (do
                      throwE ContinueFlow
                      pure ()) (do
                      pure ())
                    liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (64 :: Int))) (readArray scratch 5)) (readArray scratch 3) >>= uncurry (writeArray data_generation)
                    liftIO $ (pure (32 :: Int)) >>= writeArray scratch 7
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                    liftIO $ (liftA2 quot (readArray scratch 6) (pure (2 :: Int))) >>= writeArray scratch 9
                    liftIO $ (liftA2 quot (readArray scratch 5) (pure (2 :: Int))) >>= writeArray scratch 10
                    whileIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 7) (pure (0 :: Int))) (pure ()) $ do
                      liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (+) (readArray scratch 8) (liftA2 (*) (readArray scratch 9) (readArray scratch 7))) (readArray scratch 10)) (liftA2 (+) (readArray scratch 3) (liftA2 (*) (readArray scratch 1) (pure (87 :: Int)))) >>= uncurry (writeArray data_dirty)
                      liftIO $ (liftA2 (+) (readArray scratch 8) (liftA2 (*) (readArray scratch 7) (readArray scratch 7))) >>= writeArray scratch 8
                      liftIO $ (liftA2 quot (readArray scratch 7) (pure (2 :: Int))) >>= writeArray scratch 7
                      liftIO $ (liftA2 quot (readArray scratch 9) (pure (2 :: Int))) >>= writeArray scratch 9
                      liftIO $ (liftA2 quot (readArray scratch 10) (pure (2 :: Int))) >>= writeArray scratch 10
                      pure ()
                    pure ())
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (1365 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                    pure ()) (do
                    ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 12) >>= readArray data_dirty)) (liftA2 (+) (readArray scratch 3) (liftA2 (*) (readArray scratch 1) (pure (87 :: Int))))) (do
                      liftIO $ (liftA2 (+) (readArray scratch 11) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (readArray scratch 12) (pure (31 :: Int))))) >>= writeArray scratch 11
                      pure ()) (do
                      pure ())
                    pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 11))) (readArray scratch 3)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
