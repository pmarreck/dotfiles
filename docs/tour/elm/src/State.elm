module State exposing (Msg(..), Screen(..), Session, current, finish, select, start)

import Dict exposing (Dict)
import Json.Decode as D
import Prompt
import Tour exposing (Example, Operation(..), Reply)


type Screen
    = Running Operation
    | Success String
    | Failed String


type alias Session =
    { examples : List Example
    , chosen : Example
    , drafts : Dict String String
    , reading : Bool
    , history : Prompt.History
    , screen : Screen
    , serial : Int
    , plain : Bool
    , scroll : Int
    }


type Msg
    = Pick String
    | Route String
    | Edit String
    | Scroll Int
    | Read
    | Reset
    | Command Prompt.Action
    | Received D.Value
    | TextMode


current : Session -> String
current s =
    Tour.contents s.drafts s.chosen


start : Example -> List Example -> Session
start first examples =
    Session examples first Dict.empty False Prompt.empty (Running Run) 0 False 0


select : String -> Session -> Maybe Session
select name s =
    s.examples
        |> List.filter (\e -> e.id == name)
        |> List.head
        |> Maybe.map (\e -> { s | chosen = e, reading = False, scroll = 0 })


finish : D.Value -> Session -> Maybe (Result String Reply)
finish data s =
    case s.screen of
        Running action ->
            case D.decodeValue (D.field "serial" D.int) data of
                Err _ ->
                    Just (Err "Missing request number.")

                Ok serial ->
                    if serial == s.serial then
                        Just (D.decodeValue (Tour.reply action) data |> Result.mapError (always "Invalid engine response."))

                    else
                        Nothing

        _ ->
            Nothing
