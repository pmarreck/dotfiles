module TourTest exposing (tests)

import Expect
import Json.Decode as D
import Json.Encode as E
import Prompt
import State
import Test exposing (Test, describe, test)
import Tour exposing (Input(..), Operation(..), Reply(..))


tests : Test
tests =
    describe "Tour"
        [ test "a trailing newline terminates a record" <|
            \_ ->
                List.map Tour.lines [ "", "\n", "a", "a\n", "a\n\nb" ] |> Expect.equal [ 0, 1, 1, 1, 3 ]
        , test "reject a 25th line before running or echoing it" <|
            \_ ->
                Tour.validate (File "jobs") (String.repeat 25 "x\n") |> Expect.err
        , test "reject control sequences" <|
            \_ ->
                Tour.validate Arguments "\u{001B}[31m" |> Expect.err
        , test "successful output requires both fields" <|
            \_ ->
                D.decodeString (Tour.reply Run) """{"tag":"output","text":"15"}""" |> Expect.err
        , test "a parser response cannot masquerade as an execution" <|
            \_ ->
                D.decodeString (Tour.reply Run) """{"tag":"parsed","id":"rpn","value":null}""" |> Expect.err
        , test "a diagnostic is distinct from output" <|
            \_ ->
                D.decodeString (Tour.reply Run) """{"tag":"error","message":"Invalid"}""" |> Expect.equal (Ok (Problem "Invalid"))
        , test "empty catalogs fail initialization" <| \_ -> D.decodeString Tour.catalog "[]" |> Expect.err
        , test "ignore stale results" <| \_ -> State.finish (E.object [ ( "serial", E.int 9 ) ]) session |> Expect.equal Nothing
        , test "malformed active replies fail" <| \_ -> State.finish (E.object [ ( "serial", E.int 0 ) ]) session |> Expect.equal (Just (Err "Invalid engine response."))
        , test "restore draft and cursor after recall" <| \_ -> history |> Expect.equal { text = "draft", cursor = 2 }
        ]


session : State.Session
session =
    let
        first : Tour.Example
        first =
            Tour.Example "rpn" "rpn" "Calculate" "rpn 8" "Math" "Type" "8" Arguments
    in
    State.start first [ first ]


history : Prompt.Line
history =
    [ Prompt.Edit { text = "rpn 82", cursor = 6 }, Prompt.Submit, Prompt.Edit { text = "draft", cursor = 2 }, Prompt.Previous, Prompt.Next ]
        |> List.foldl Prompt.change Prompt.empty
        |> .line
