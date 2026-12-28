module Main (main) where

import qualified Data.Set as Set
import SexpLayout
  ( ContainerFocus (..),
    SexpLayout (..),
    SexpTree (..),
    focusWindow,
    insertNewLeaves,
    pruneTree,
    sexpLayout,
  )
import Test.Tasty (defaultMain, testGroup)
import Test.Tasty.HUnit (assertEqual, testCase)
import qualified XMonad.StackSet as W
import Data.Maybe (maybeToList)

newtype DummyLayout a = DummyLayout String
  deriving (Show, Read, Eq)

type Tree = SexpTree DummyLayout Int

mkContainer :: String -> W.Stack Tree -> ContainerFocus -> Tree
mkContainer name = Container (DummyLayout name)

main :: IO ()
main =
  defaultMain $
    testGroup
      "SexpLayout"
      [ testCase "initial sexpLayout has no tree or focus" $ do
          let lay = sexpLayout (DummyLayout "tall") :: SexpLayout DummyLayout Int
          assertEqual "defaultLayout" (DummyLayout "tall") (defaultLayout lay)
          assertEqual "tree" Nothing (tree lay)
          assertEqual "lastFocused" Nothing (lastFocused lay),
        pruneTests,
        insertTests,
        focusWindowTests
      ]

pruneTests =
  testGroup
    "pruneTree"
    [ testCase "promotes next down sibling when focused leaf is pruned" $ do
        let stk = W.Stack (Leaf 2) [Leaf 1] [Leaf 3]
            t = mkContainer "h" stk FocusOnChild
            expected = Just (mkContainer "h" (W.Stack (Leaf 3) [Leaf 1] []) FocusOnChild)
        assertEqual "pruned" expected (pruneTree (Set.fromList [1, 3]) t),
      testCase "falls back to up sibling when down is empty" $ do
        let stk = W.Stack (Leaf 3) [Leaf 2, Leaf 1] []
            t = mkContainer "h" stk FocusOnChild
            expected = Just (mkContainer "h" (W.Stack (Leaf 2) [Leaf 1] []) FocusOnChild)
        assertEqual "pruned" expected (pruneTree (Set.fromList [1, 2]) t),
      testCase "drops container when all leaves are pruned" $ do
        let t = mkContainer "h" (W.Stack (Leaf 1) [] [Leaf 2]) FocusOnChild
        assertEqual "pruned" Nothing (pruneTree (Set.fromList [99]) t),
      testCase "preserves single-element container" $ do
        let t = mkContainer "h" (W.Stack (Leaf 1) [] []) FocusOnChild
        assertEqual "pruned" (Just t) (pruneTree (Set.fromList [1]) t)
    ]

insertTests =
  testGroup
    "insertNewLeaves"
    [ testCase "appends to container itself when FocusContainer" $ do
        let t = mkContainer "h" (W.Stack (Leaf 1) [] []) FocusContainer
            got = insertNewLeaves [Leaf 2, Leaf 3] t
            expected = mkContainer "h" (W.Stack (Leaf 1) [] [Leaf 2, Leaf 3]) FocusContainer
        assertEqual "inserted" expected got,
      testCase "inserts as sibling when focused child is a Leaf" $ do
        let t = mkContainer "h" (W.Stack (Leaf 1) [] []) FocusOnChild
            got = insertNewLeaves [Leaf 2] t
            expected = mkContainer "h" (W.Stack (Leaf 1) [] [Leaf 2]) FocusOnChild
        assertEqual "inserted" expected got,
      testCase "descends into focused child container" $ do
        let inner = mkContainer "v" (W.Stack (Leaf 2) [] []) FocusContainer
            t = mkContainer "h" (W.Stack inner [Leaf 1] []) FocusOnChild
            inner' = mkContainer "v" (W.Stack (Leaf 2) [] [Leaf 3]) FocusContainer
            expected = mkContainer "h" (W.Stack inner' [Leaf 1] []) FocusOnChild
        assertEqual "inserted" expected (insertNewLeaves [Leaf 3] t)
    ]

focusWindowTests =
  testGroup
    "focusWindow"
    [ testCase "moves zipper focus along nested path to target window" $ do
        let leftSub = mkContainer "v" (W.Stack (Leaf 1) [] [Leaf 2]) FocusOnChild
            rightSub = mkContainer "v" (W.Stack (Leaf 3) [] [Leaf 4]) FocusOnChild
            t = mkContainer "h" (W.Stack leftSub [] [rightSub]) FocusOnChild
            rightSub' = mkContainer "v" (W.Stack (Leaf 4) [Leaf 3] []) FocusOnChild
            expected = mkContainer "h" (W.Stack rightSub' [leftSub] []) FocusOnChild
        assertEqual "focused" expected (focusWindow 4 t),
      testCase "preserves exact W.Stack up/down orientation when focusing last sibling" $ do
        let stk = W.Stack (Leaf 2) [Leaf 1] [Leaf 3, Leaf 4]
            t = mkContainer "h" stk FocusOnChild
            got = focusWindow 4 t
            expected = mkContainer "h" (W.Stack (Leaf 4) [Leaf 3, Leaf 2, Leaf 1] []) FocusOnChild
        assertEqual "exact zipper" expected got
        assertEqual "integrated order" [1, 2, 3, 4] (concatMap leavesList (maybeToList (Just got))),
      testCase "preserves exact W.Stack up/down orientation when focusing first sibling" $ do
        let stk = W.Stack (Leaf 3) [Leaf 2, Leaf 1] [Leaf 4]
            t = mkContainer "h" stk FocusOnChild
            got = focusWindow 1 t
            expected = mkContainer "h" (W.Stack (Leaf 1) [] [Leaf 2, Leaf 3, Leaf 4]) FocusOnChild
        assertEqual "exact zipper" expected got,
      testCase "preserves exact W.Stack up/down orientation when focusing middle sibling" $ do
        let stk = W.Stack (Leaf 1) [] [Leaf 2, Leaf 3, Leaf 4]
            t = mkContainer "h" stk FocusOnChild
            got = focusWindow 3 t
            expected = mkContainer "h" (W.Stack (Leaf 3) [Leaf 2, Leaf 1] [Leaf 4]) FocusOnChild
        assertEqual "exact zipper" expected got,
      testCase "updates FocusContainer to FocusOnChild along matched path" $ do
        let inner = mkContainer "v" (W.Stack (Leaf 10) [] [Leaf 20]) FocusContainer
            t = mkContainer "h" (W.Stack (Leaf 1) [] [inner]) FocusContainer
            inner' = mkContainer "v" (W.Stack (Leaf 20) [Leaf 10] []) FocusOnChild
            expected = mkContainer "h" (W.Stack inner' [Leaf 1] []) FocusOnChild
        assertEqual "focusMode updated" expected (focusWindow 20 t),
      testCase "leaves tree unchanged if target window is absent" $ do
        let t = mkContainer "h" (W.Stack (Leaf 1) [] [Leaf 2]) FocusContainer
        assertEqual "unchanged" t (focusWindow 99 t)
    ]
  where
    leavesList (Leaf w) = [w]
    leavesList (Container _ s _) = concatMap leavesList (W.integrate s)
