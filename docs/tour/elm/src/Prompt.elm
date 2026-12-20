module Prompt exposing (Action(..), History, Line, change, empty, view)

import Html exposing (Html, button, form, label, node, text, textarea)
import Html.Attributes exposing (attribute, autocomplete, for, id, maxlength, placeholder, rows, spellcheck, type_, value)
import Html.Events exposing (custom, on, onSubmit)
import Json.Decode as D


type alias Line =
    { text : String, cursor : Int }


type alias History =
    { line : Line, older : List String, newer : List Line }


type Action
    = Edit Line
    | Previous
    | Next
    | Home
    | End
    | Submit


empty : History
empty =
    { line = { text = "", cursor = 0 }, older = [], newer = [] }


change : Action -> History -> History
change action h =
    let
        line : Line
        line =
            h.line
    in
    case action of
        Edit l ->
            { h | line = l }

        Previous ->
            case h.older of
                first :: rest ->
                    History (Line first (String.length first)) rest (line :: h.newer)

                [] ->
                    h

        Next ->
            case h.newer of
                first :: rest ->
                    History first (line.text :: h.older) rest

                [] ->
                    h

        Home ->
            { h | line = { line | cursor = 0 } }

        End ->
            { h | line = { line | cursor = String.length line.text } }

        Submit ->
            let
                entries : List String
                entries =
                    List.map .text (List.drop 1 (List.reverse h.newer)) ++ h.older
            in
            { empty
                | older =
                    List.take 20
                        (if line.text == "" then
                            entries

                         else
                            line.text :: entries
                        )
            }


key : D.Decoder ( Action, Bool )
key =
    D.map3
        (\name shift composing ->
            if shift || composing then
                ""

            else
                name
        )
        (D.field "key" D.string)
        (D.field "shiftKey" D.bool)
        (D.field "isComposing" D.bool)
        |> D.andThen
            (\name ->
                case name of
                    "ArrowUp" ->
                        D.succeed ( Previous, True )

                    "ArrowDown" ->
                        D.succeed ( Next, True )

                    "Home" ->
                        D.succeed ( Home, True )

                    "End" ->
                        D.succeed ( End, True )

                    "Enter" ->
                        D.succeed ( Submit, True )

                    _ ->
                        D.fail "Native editing"
            )


view : History -> Html Action
view h =
    let
        edit : D.Decoder Action
        edit =
            D.map2 (\s pos -> Edit (Line s pos))
                (D.at [ "target", "value" ] D.string)
                (D.at [ "target", "selectionStart" ] D.int)
    in
    form [ autocomplete False, onSubmit Submit ]
        [ label [ for "cmd" ] [ text "$" ]
        , node "command-line"
            []
            [ textarea
                [ id "cmd"
                , attribute "aria-label" "Command"
                , attribute "aria-describedby" "help"
                , maxlength 160
                , spellcheck False
                , attribute "autocapitalize" "off"
                , rows 1
                , attribute "enterkeyhint" "go"
                , placeholder "Type a tool name"
                , value h.line.text
                , on "input" edit
                , on "selectionchange" edit
                , custom "keydown" (D.map (\( msg, prevent ) -> { message = msg, preventDefault = prevent, stopPropagation = True }) key)
                ]
                []
            ]
        , button [ type_ "submit" ] [ text "Run ↵" ]
        ]
