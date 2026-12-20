{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.IORef
import Data.Word (Word32)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = fmap fromIntegral runApplication

runApplication :: IO Int
runApplication = do
  v_edge <- newArray (0, 16383) 0 :: IO (IOUArray Int Int)
  v_fail <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_output <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_queue <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_symbol p_word p_offset p_dictionary = fmap (either id id) . runExceptT $ do
        v_word <- liftIO (newIORef p_word)
        v_offset <- liftIO (newIORef p_offset)
        v_dictionary <- liftIO (newIORef p_dictionary)
        liftIO (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 quot (readIORef v_word) (liftA2 (+) (readIORef v_offset) (pure (1 :: Int)))) (pure (37 :: Int))) (liftA2 (*) (liftA2 rem (readIORef v_word) (liftA2 (+) (readIORef v_offset) (pure (3 :: Int)))) (pure (53 :: Int)))) (liftA2 (*) (readIORef v_offset) (readIORef v_dictionary))) (pure (16 :: Int))) >>= throwE
        pure ()
        pure (0 :: Int)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_dictionary <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_dictionary) (pure (16 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (16384 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_edge)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (1024 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_fail)
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_output)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          v_nodes <- liftIO ((pure (1 :: Int)) >>= newIORef)
          v_word <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_word) (pure (96 :: Int))) $ do
            v_length <- liftIO ((liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (readIORef v_word) (readIORef v_dictionary)) (pure (8 :: Int)))) >>= newIORef)
            v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_state <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_pos) (readIORef v_length)) $ do
              v_key <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_state) (pure (16 :: Int))) (((readIORef v_word) >>= \arg_0 -> (readIORef v_pos) >>= \arg_1 -> (readIORef v_dictionary) >>= \arg_2 -> fn_symbol arg_0 arg_1 arg_2))) >>= newIORef)
              ifIO (liftA2 (==) (((readIORef v_key) >>= readArray v_edge)) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_key) (readIORef v_nodes) >>= uncurry (writeArray v_edge)
                liftIO $ (liftA2 (+) (readIORef v_nodes) (pure (1 :: Int))) >>= writeIORef v_nodes
                pure ()) (do
                pure ())
              liftIO $ (((readIORef v_key) >>= readArray v_edge)) >>= writeIORef v_state
              liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
              pure ()
            liftIO $ liftA2 (,) (readIORef v_state) (liftA2 (+) (liftA2 (+) (((readIORef v_state) >>= readArray v_output)) (readIORef v_word)) (pure (1 :: Int))) >>= uncurry (writeArray v_output)
            liftIO $ (liftA2 (+) (readIORef v_word) (pure (1 :: Int))) >>= writeIORef v_word
            pure ()
          v_read <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_written <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (16 :: Int))) $ do
            ifIO (liftA2 (/=) (((readIORef v_i) >>= readArray v_edge)) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_written) (((readIORef v_i) >>= readArray v_edge)) >>= uncurry (writeArray v_queue)
              liftIO $ (liftA2 (+) (readIORef v_written) (pure (1 :: Int))) >>= writeIORef v_written
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          whileIO (liftA2 (<) (readIORef v_read) (readIORef v_written)) $ do
            v_node <- liftIO ((((readIORef v_read) >>= readArray v_queue)) >>= newIORef)
            liftIO $ (liftA2 (+) (readIORef v_read) (pure (1 :: Int))) >>= writeIORef v_read
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
            whileIO (liftA2 (<) (readIORef v_i) (pure (16 :: Int))) $ do
              v_slot <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_node) (pure (16 :: Int))) (readIORef v_i)) >>= newIORef)
              v_next <- liftIO ((((readIORef v_slot) >>= readArray v_edge)) >>= newIORef)
              v_fallback <- liftIO ((((liftA2 (+) (liftA2 (*) (((readIORef v_node) >>= readArray v_fail)) (pure (16 :: Int))) (readIORef v_i)) >>= readArray v_edge)) >>= newIORef)
              ifIO (liftA2 (==) (readIORef v_next) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_fallback) >>= uncurry (writeArray v_edge)
                pure ()) (do
                liftIO $ liftA2 (,) (readIORef v_next) (readIORef v_fallback) >>= uncurry (writeArray v_fail)
                liftIO $ liftA2 (,) (readIORef v_next) (liftA2 (+) (((readIORef v_next) >>= readArray v_output)) (((readIORef v_fallback) >>= readArray v_output))) >>= uncurry (writeArray v_output)
                liftIO $ liftA2 (,) (readIORef v_written) (readIORef v_next) >>= uncurry (writeArray v_queue)
                liftIO $ (liftA2 (+) (readIORef v_written) (pure (1 :: Int))) >>= writeIORef v_written
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
              pure ()
            pure ()
          v_state <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (16384 :: Int))) $ do
            v_slot <- liftIO ((liftA2 rem (readIORef v_i) (pure (29 :: Int))) >>= newIORef)
            v_word <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (29 :: Int))) (pure (37 :: Int))) (liftA2 (*) (readIORef v_dictionary) (pure (13 :: Int)))) (pure (96 :: Int))) >>= newIORef)
            v_ch <- liftIO ((liftA2 rem (liftA2 quot (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (893 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (7 :: Int))) (pure (71 :: Int)))) (pure (13 :: Int))) (pure (16 :: Int))) >>= newIORef)
            ifIO (liftA2 (<) (readIORef v_slot) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (readIORef v_word) (readIORef v_dictionary)) (pure (8 :: Int))))) (do
              liftIO $ (((readIORef v_word) >>= \arg_0 -> (readIORef v_slot) >>= \arg_1 -> (readIORef v_dictionary) >>= \arg_2 -> fn_symbol arg_0 arg_1 arg_2)) >>= writeIORef v_ch
              pure ()) (do
              pure ())
            liftIO $ (((liftA2 (+) (liftA2 (*) (readIORef v_state) (pure (16 :: Int))) (readIORef v_ch)) >>= readArray v_edge)) >>= writeIORef v_state
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_state) >>= readArray v_output)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_dictionary) (pure (1 :: Int))) >>= writeIORef v_dictionary
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
