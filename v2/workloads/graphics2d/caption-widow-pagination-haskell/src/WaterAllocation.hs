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
  data_page_lines <- newArray (0, 255) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 9) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (47 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            liftIO $ (liftA2 (+) (pure (29 :: Int)) (liftA2 rem (readArray scratch 1) (pure (12 :: Int)))) >>= writeArray scratch 4
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (150 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (17 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (7 :: Int))) (pure (29 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (52 :: Int)))) >>= writeArray scratch 6
                whileIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 6) (pure (0 :: Int))) (pure ()) $ do
                  liftIO $ (liftA2 (-) (readArray scratch 4) (readArray scratch 3)) >>= writeArray scratch 7
                  ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (2 :: Int))) (do
                    liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray data_page_lines)
                    liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
                    throwE ContinueFlow
                    pure ()) (do
                    pure ())
                  ifIO (liftA2 (\a b -> fromEnum ((<=) a b)) (readArray scratch 6) (readArray scratch 7)) (do
                    liftIO $ (liftA2 (+) (readArray scratch 3) (readArray scratch 6)) >>= writeArray scratch 3
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
                    pure ()) (do
                    liftIO $ (((liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 (-) (readArray scratch 6) (readArray scratch 7)) (pure (1 :: Int))) >>= \test -> if test /= 0 then (liftA2 (-) (readArray scratch 7) (pure (1 :: Int))) else (readArray scratch 7))) >>= writeArray scratch 8
                    ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 8) (pure (2 :: Int))) (do
                      liftIO $ (liftA2 (+) (readArray scratch 3) (readArray scratch 8)) >>= writeArray scratch 3
                      liftIO $ (liftA2 (-) (readArray scratch 6) (readArray scratch 8)) >>= writeArray scratch 6
                      pure ()) (do
                      pure ())
                    liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray data_page_lines)
                    liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
                    pure ())
                  pure ()
                ifIO (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 3) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (readArray scratch 4))))) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                  pure ()) (do
                  pure ())
                pure ())
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray data_page_lines)
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (liftA2 (+) (readArray scratch 2) (pure (1 :: Int)))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (13 :: Int)) (((readArray scratch 9) >>= readArray data_page_lines)))) (readArray scratch 9)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
