port module Main exposing (Model, main)

import Browser
import Dict
import Html exposing (Html, div, text)
import Html.Attributes exposing (attribute)
import Json.Decode as D
import Prompt
import State exposing (Msg(..), Screen(..), Session, current)
import Tour exposing (Input(..), Operation(..), Reply(..))
import View


port request : { serial : Int, action : String, id : String, value : String } -> Cmd msg


port answer : (D.Value -> msg) -> Sub msg


port fragment : (String -> msg) -> Sub msg


port present : { hash : String, title : String, move : Bool, focus : Bool } -> Cmd msg


port setCursor : Int -> Cmd msg


type Model
    = Unavailable String
    | Ready Session


main : Program D.Value Model Msg
main =
    Browser.element
        { init = init
        , view = view
        , update = update
        , subscriptions = \_ -> Sub.batch [ answer Received, fragment Route ]
        }


init : D.Value -> ( Model, Cmd Msg )
init flags =
    case
        D.decodeValue
            (D.map3 (\a b c -> ( a, b, c ))
                (D.field "available" D.bool)
                (D.field "hash" D.string)
                (D.field "examples" Tour.catalog)
            )
            flags
    of
        Err _ ->
            ( Unavailable "Could not load the example list.", Cmd.none )

        Ok ( False, _, _ ) ->
            ( Unavailable "WebAssembly is unavailable. Read the sample runs below.", Cmd.none )

        Ok ( True, hash, ( first, examples ) ) ->
            let
                s : Session
                s =
                    State.start first examples
            in
            if String.startsWith "#demo-" hash then
                route hash s

            else
                display False False (hash == "") s


view : Model -> Html Msg
view model =
    case model of
        Unavailable message ->
            div [ attribute "role" "alert" ] [ text message ]

        Ready s ->
            View.playground s


unchanged : Session -> ( Model, Cmd Msg )
unchanged s =
    ( Ready s, Cmd.none )


fail : String -> Session -> ( Model, Cmd Msg )
fail message s =
    unchanged { s | screen = Failed (diagnostic s ++ "\n" ++ message), reading = False }


diagnostic : Session -> String
diagnostic s =
    case s.screen of
        Running (Parse line) ->
            "$ " ++ line

        _ ->
            case s.chosen.input of
                File _ ->
                    "$ " ++ s.chosen.cmd

                _ ->
                    "$ " ++ s.chosen.tool ++ " " ++ current s


send : Operation -> Session -> ( Model, Cmd Msg )
send operation s =
    let
        ( action, value ) =
            case operation of
                Parse line ->
                    ( "parse", line )

                Run ->
                    ( "run", current s )
    in
    ( Ready { s | screen = Running operation, serial = s.serial + 1 }
    , request { serial = s.serial + 1, action = action, id = s.chosen.id, value = value }
    )


run : Session -> ( Model, Cmd Msg )
run s =
    case Tour.validate s.chosen.input (current s) of
        Err message ->
            fail message s

        Ok value ->
            case ( s.reading, s.chosen.input ) of
                ( True, File path ) ->
                    unchanged { s | screen = Success ("$ cat " ++ path ++ "\n" ++ value) }

                _ ->
                    send Run s


display : Bool -> Bool -> Bool -> Session -> ( Model, Cmd Msg )
display push move focus s =
    let
        ( model, cmd ) =
            run s
    in
    ( model
    , Cmd.batch
        [ cmd
        , present
            { hash =
                if push then
                    "#demo-" ++ s.chosen.id

                else
                    ""
            , title = s.chosen.tool
            , move = move
            , focus = focus
            }
        ]
    )


choose : Bool -> String -> Maybe String -> Session -> ( Model, Cmd Msg )
choose push name input s =
    case State.select name s of
        Nothing ->
            fail "Unknown example. Choose a listed command." s

        Just next ->
            let
                drafts : Dict.Dict String String
                drafts =
                    case input of
                        Just v ->
                            Dict.insert (Tour.key next.chosen) v s.drafts

                        Nothing ->
                            s.drafts
            in
            display push True True { next | drafts = drafts }


route : String -> Session -> ( Model, Cmd Msg )
route hash s =
    if String.startsWith "#demo-" hash then
        choose False (String.dropLeft 6 hash) Nothing s

    else if hash == "" then
        case List.head s.examples of
            Just first ->
                display False False False { s | chosen = first, reading = False, scroll = 0 }

            Nothing ->
                fail "No examples." s

    else
        unchanged s


submit : String -> Session -> ( Model, Cmd Msg )
submit line s =
    if line == "" then
        run { s | reading = False }

    else if line == "help" then
        unchanged { s | reading = False, screen = Success ("$ help\nEnter a listed tool or its command. Try rpn 82 82 +\nCurrent example\n$ " ++ s.chosen.cmd) }

    else if String.startsWith "cat " line && s.chosen.input == File (String.dropLeft 4 line) then
        run { s | reading = True }

    else
        send (Parse line) { s | reading = False }


receive : D.Value -> Session -> ( Model, Cmd Msg )
receive data s =
    case State.finish data s of
        Nothing ->
            unchanged s

        Just (Err error) ->
            fail error s

        Just (Ok reply) ->
            case reply of
                Output cmd result ->
                    unchanged { s | screen = Success ("$ " ++ cmd ++ "\n" ++ result) }

                Problem message ->
                    fail message s

                Parsed name value ->
                    choose True name value s


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case model of
        Unavailable _ ->
            ( model, Cmd.none )

        Ready s ->
            case msg of
                TextMode ->
                    unchanged { s | plain = True }

                Pick name ->
                    choose True name Nothing s

                Route hash ->
                    route hash s

                Edit value ->
                    run { s | drafts = Dict.insert (Tour.key s.chosen) value s.drafts, reading = False }

                Scroll offset ->
                    unchanged { s | scroll = offset }

                Read ->
                    run { s | reading = not s.reading }

                Reset ->
                    display False
                        False
                        True
                        { s
                            | drafts = Dict.remove (Tour.key s.chosen) s.drafts
                            , history = Prompt.empty
                            , reading = False
                            , scroll = 0
                        }

                Received data ->
                    receive data s

                Command action ->
                    let
                        h : Prompt.History
                        h =
                            Prompt.change action s.history

                        next : Session
                        next =
                            { s | history = h }
                    in
                    case action of
                        Prompt.Submit ->
                            submit s.history.line.text next

                        Prompt.Edit _ ->
                            unchanged next

                        _ ->
                            ( Ready next, setCursor h.line.cursor )
