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
  data_pages <- newArray (0, 26) 0 :: IO (IOUArray Int Int)
  data_accessed <- newArray (0, 26) 0 :: IO (IOUArray Int Int)
  data_dirty <- newArray (0, 26) 0 :: IO (IOUArray Int Int)
  data_owner <- newArray (0, 175) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 9) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (53 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (176 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray data_owner)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (27 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 3) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray data_pages)
                liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_accessed)
                liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_dirty)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (2411 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 quot (readArray scratch 5) (pure (113 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (5 :: Int)))) (pure (8 :: Int))) >>= writeArray scratch 6
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (13 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (41 :: Int))) (pure (31 :: Int)))) (pure (176 :: Int))) >>= writeArray scratch 7
                liftIO $ (((readArray scratch 7) >>= readArray data_owner)) >>= writeArray scratch 8
                liftIO $ (pure (1 :: Int)) >>= writeArray scratch 9
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (0 :: Int))) (do
                  liftIO $ (pure (5 :: Int)) >>= writeArray scratch 9
                  whileIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((readArray scratch 4) >>= readArray data_accessed)) (pure (0 :: Int))) (pure ()) $ do
                    liftIO $ liftA2 (,) (readArray scratch 4) (pure (0 :: Int)) >>= uncurry (writeArray data_accessed)
                    liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) (pure (27 :: Int))) >>= writeArray scratch 4
                    pure ()
                  liftIO $ (readArray scratch 4) >>= writeArray scratch 8
                  ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (((readArray scratch 8) >>= readArray data_pages)) (pure (0 :: Int))) (do
                    liftIO $ liftA2 (,) (((readArray scratch 8) >>= readArray data_pages)) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray data_owner)
                    ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((readArray scratch 8) >>= readArray data_dirty)) (pure (0 :: Int))) (do
                      liftIO $ (liftA2 (+) (readArray scratch 9) (pure (17 :: Int))) >>= writeArray scratch 9
                      pure ()) (do
                      pure ())
                    pure ()) (do
                    pure ())
                  liftIO $ liftA2 (,) (readArray scratch 8) (pure (0 :: Int)) >>= uncurry (writeArray data_dirty)
                  liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 7) >>= uncurry (writeArray data_pages)
                  liftIO $ liftA2 (,) (readArray scratch 7) (readArray scratch 8) >>= uncurry (writeArray data_owner)
                  liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) (pure (27 :: Int))) >>= writeArray scratch 4
                  pure ()) (do
                  pure ())
                liftIO $ liftA2 (,) (readArray scratch 8) (pure (1 :: Int)) >>= uncurry (writeArray data_accessed)
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (readArray scratch 5) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (31 :: Int))) (pure (7 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 8) (pure (1 :: Int)) >>= uncurry (writeArray data_dirty)
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 7))) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 9))) (readArray scratch 4)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
