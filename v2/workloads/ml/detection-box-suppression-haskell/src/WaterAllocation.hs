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
  data_left <- newArray (0, 111) 0 :: IO (IOUArray Int Int)
  data_top <- newArray (0, 111) 0 :: IO (IOUArray Int Int)
  data_wide <- newArray (0, 111) 0 :: IO (IOUArray Int Int)
  data_high <- newArray (0, 111) 0 :: IO (IOUArray Int Int)
  data_score <- newArray (0, 111) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 20) 0 :: IO (IOUArray Int Int)
  let fn_overlap arg_a arg_b = answer $ do
        liftIO (writeArray scratch 0 arg_a)
        liftIO (writeArray scratch 1 arg_b)
        liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 0) >>= readArray data_left)) (((readArray scratch 1) >>= readArray data_left))) >>= \test -> if test /= 0 then (((readArray scratch 0) >>= readArray data_left)) else (((readArray scratch 1) >>= readArray data_left)))) >>= writeArray scratch 2
        liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 0) >>= readArray data_top)) (((readArray scratch 1) >>= readArray data_top))) >>= \test -> if test /= 0 then (((readArray scratch 0) >>= readArray data_top)) else (((readArray scratch 1) >>= readArray data_top)))) >>= writeArray scratch 3
        liftIO $ (liftA2 (+) (((readArray scratch 0) >>= readArray data_left)) (((readArray scratch 0) >>= readArray data_wide))) >>= writeArray scratch 4
        liftIO $ (liftA2 (+) (((readArray scratch 1) >>= readArray data_left)) (((readArray scratch 1) >>= readArray data_wide))) >>= writeArray scratch 5
        liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (readArray scratch 5)) >>= \test -> if test /= 0 then (readArray scratch 4) else (readArray scratch 5))) >>= writeArray scratch 6
        liftIO $ (liftA2 (+) (((readArray scratch 0) >>= readArray data_top)) (((readArray scratch 0) >>= readArray data_high))) >>= writeArray scratch 7
        liftIO $ (liftA2 (+) (((readArray scratch 1) >>= readArray data_top)) (((readArray scratch 1) >>= readArray data_high))) >>= writeArray scratch 8
        liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (readArray scratch 8)) >>= \test -> if test /= 0 then (readArray scratch 7) else (readArray scratch 8))) >>= writeArray scratch 9
        ifIO (((liftA2 (\a b -> fromEnum ((<=) a b)) (readArray scratch 6) (readArray scratch 2)) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((<=) a b)) (readArray scratch 9) (readArray scratch 3))))) (do
          liftIO (pure 0) >>= throwE . Returned
          pure ()) (do
          pure ())
        liftIO $ (liftA2 (*) (liftA2 (-) (readArray scratch 6) (readArray scratch 2)) (liftA2 (-) (readArray scratch 9) (readArray scratch 3))) >>= writeArray scratch 10
        liftIO $ (liftA2 (-) (liftA2 (+) (liftA2 (*) (((readArray scratch 0) >>= readArray data_wide)) (((readArray scratch 0) >>= readArray data_high))) (liftA2 (*) (((readArray scratch 1) >>= readArray data_wide)) (((readArray scratch 1) >>= readArray data_high)))) (readArray scratch 10)) >>= writeArray scratch 11
        liftIO (liftA2 (\a b -> fromEnum ((>) a b)) (liftA2 (*) (readArray scratch 10) (pure (5 :: Int))) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 11))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 12
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (pure (157 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (pure (112 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                pure ()) (do
                liftIO $ (liftA2 rem (readArray scratch 14) (pure (13 :: Int))) >>= writeArray scratch 15
                liftIO $ liftA2 (,) (readArray scratch 14) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 15) (pure (71 :: Int))) (liftA2 (*) (readArray scratch 13) (pure (17 :: Int)))) (pure (190 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 14) (pure (13 :: Int))) (pure (2 :: Int)))) >>= uncurry (writeArray data_left)
                liftIO $ liftA2 (,) (readArray scratch 14) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 15) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 13) (pure (41 :: Int)))) (pure (128 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 14) (pure (13 :: Int))) (pure (3 :: Int)))) >>= uncurry (writeArray data_top)
                liftIO $ liftA2 (,) (readArray scratch 14) (liftA2 (+) (pure (17 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 14) (pure (11 :: Int))) (liftA2 (*) (readArray scratch 13) (pure (7 :: Int)))) (pure (33 :: Int)))) >>= uncurry (writeArray data_wide)
                liftIO $ liftA2 (,) (readArray scratch 14) (liftA2 (+) (pure (15 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 14) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 13) (pure (17 :: Int)))) (pure (34 :: Int)))) >>= uncurry (writeArray data_high)
                liftIO $ liftA2 (,) (readArray scratch 14) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 14) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 13) (pure (31 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 14) (pure (11 :: Int))) (pure (19 :: Int)))) (pure (1000 :: Int)))) >>= uncurry (writeArray data_score)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 16) (pure (112 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 16)) >>= writeArray scratch 16
                pure ()) (do
                liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 17
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 18
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 19) (pure (112 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 19)) >>= writeArray scratch 19
                    pure ()) (do
                    ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 19) >>= readArray data_score)) (readArray scratch 18)) (do
                      liftIO $ (((readArray scratch 19) >>= readArray data_score)) >>= writeArray scratch 18
                      liftIO $ (readArray scratch 19) >>= writeArray scratch 17
                      pure ()) (do
                      pure ())
                    pure ())
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 17) (pure (0 :: Int))) (do
                  throwE BreakFlow
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 12) (pure (31 :: Int))) (liftA2 (*) (pure (3 :: Int)) (readArray scratch 17))) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 18))) (pure (16777213 :: Int))) >>= writeArray scratch 12
                liftIO $ liftA2 (,) (readArray scratch 17) (pure (0 :: Int)) >>= uncurry (writeArray data_score)
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 20
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 20) (pure (112 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 20)) >>= writeArray scratch 20
                    pure ()) (do
                    ifIO (((liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 20) >>= readArray data_score)) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (((readArray scratch 17) >>= \arg_0 -> (readArray scratch 20) >>= \arg_1 -> fn_overlap arg_0 arg_1))))) (do
                      liftIO $ liftA2 (,) (readArray scratch 20) (pure (0 :: Int)) >>= uncurry (writeArray data_score)
                      pure ()) (do
                      pure ())
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 12) >>= throwE . Returned
        pure ()
  fn_benchmark
