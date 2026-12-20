module View exposing (playground)

import Html exposing (Html, a, button, code, div, h2, h3, input, label, node, optgroup, option, p, pre, section, select, span, text, textarea)
import Html.Attributes as A exposing (attribute, class, for, href, id, type_, value)
import Html.Events exposing (on, onClick, onInput)
import Json.Decode as D
import Json.Encode as E
import Prompt
import Set
import State exposing (Msg(..), Screen(..), Session, current)
import Tour exposing (Example, Input(..))


type alias Group =
    ( String, List Example )


group : Example -> List Group -> List Group
group e groups =
    case groups of
        ( name, items ) :: rest ->
            if name == e.category then
                ( name, e :: items ) :: rest

            else
                ( e.category, [ e ] ) :: groups

        [] ->
            [ ( e.category, [ e ] ) ]


hash : Example -> String
hash e =
    "#demo-" ++ e.id


picker : Example -> List Group -> Html Msg
picker chosen groups =
    let
        item : Example -> Html Msg
        item e =
            option [ value e.id, A.selected (e.id == chosen.id) ] [ text (e.tool ++ "  ·  " ++ e.label) ]
    in
    select [ id "picker", attribute "aria-label" "Choose an example", onInput Pick ]
        (List.map (\( name, items ) -> optgroup [ attribute "label" name ] (List.map item items)) groups)


pager : Session -> Html Msg
pager s =
    let
        total : Int
        total =
            List.length s.examples

        index : Int
        index =
            List.indexedMap Tuple.pair s.examples
                |> List.filter (\( _, e ) -> e.id == s.chosen.id)
                |> List.head
                |> Maybe.map Tuple.first
                |> Maybe.withDefault 0

        link : Int -> String -> String -> String -> Html Msg
        link offset ident description arrow =
            a
                [ id ident
                , attribute "aria-label" description
                , href (s.examples |> List.drop (modBy total (index + offset)) |> List.head |> Maybe.withDefault s.chosen |> hash)
                ]
                [ text arrow ]
    in
    div [ class "pager" ]
        [ link -1 "prev" "Previous example" "←"
        , span [ id "position" ] [ text (String.fromInt (index + 1) ++ " / " ++ String.fromInt total) ]
        , link 1 "next" "Next example" "→"
        ]


sliders : Session -> Html Msg
sliders s =
    let
        order : List String -> List String
        order values =
            if s.chosen.id == "rule30" then
                values

            else
                List.reverse values

        ( width, steps ) =
            case order (String.words (current s)) of
                [ w, h ] ->
                    ( w, h )

                _ ->
                    ( "41", "12" )

        slider : String -> String -> String -> String -> String -> (String -> List String) -> Html Msg
        slider name ident low high number pair =
            label []
                [ text name
                , input
                    [ id ident
                    , type_ "range"
                    , A.min low
                    , A.max high
                    , value number
                    , onInput (pair >> order >> String.join " " >> Edit)
                    ]
                    []
                ]
    in
    div [ id "sliders" ]
        [ slider "Columns" "width" "9" "64" width (\v -> [ v, steps ])
        , slider "Rows" "steps" "1" "24" steps (\v -> [ width, v ])
        ]


editor : Session -> Html Msg
editor s =
    let
        count : Int
        count =
            Tour.lines (current s)

        ( name, isFile ) =
            case s.chosen.input of
                File path ->
                    ( "~/" ++ path, True )

                _ ->
                    ( "Arguments", False )

        pattern : Bool
        pattern =
            s.chosen.input == Pattern
    in
    section [ A.classList [ ( "editor", True ), ( "pattern", pattern ) ] ]
        [ div [ class "bar" ]
            [ label [ for "file" ] [ span [ attribute "aria-hidden" "true" ] [ text "▤" ], span [ id "filename" ] [ text name ] ]
            , span [ id "total", A.hidden (not isFile) ]
                [ text
                    (String.fromInt count
                        ++ (if count == 1 then
                                " line"

                            else
                                " lines"
                           )
                    )
                ]
            , button
                [ id "read"
                , A.hidden (not isFile)
                , attribute "aria-pressed"
                    (if s.reading then
                        "true"

                     else
                        "false"
                    )
                , onClick Read
                ]
                [ text "Read file" ]
            ]
        , div [ class "paper" ]
            [ pre [ id "numbers", attribute "aria-hidden" "true", A.property "scrollTop" (E.int s.scroll) ]
                [ text (List.range 1 (min 25 count) |> List.map String.fromInt |> String.join "\n") ]
            , textarea
                [ id "file"
                , A.maxlength
                    (if isFile then
                        1000

                     else
                        96
                    )
                , A.rows 7
                , A.spellcheck False
                , attribute "autocapitalize" "off"
                , attribute "wrap"
                    (if isFile then
                        "off"

                     else
                        "soft"
                    )
                , attribute "aria-describedby" "hint"
                , value (current s)
                , onInput Edit
                , on "scroll" (D.map (round >> Scroll) (D.at [ "target", "scrollTop" ] D.float))
                ]
                []
            ]
        , if pattern then
            sliders s

          else
            text ""
        ]


console : Session -> Html Msg
console s =
    let
        ( status, transcript ) =
            case s.screen of
                Running _ ->
                    ( "Running…", "" )

                Failed message ->
                    ( "Error", message )

                Success output ->
                    ( "Exit 0", output )

        graphic : Bool
        graphic =
            s.chosen.input == Pattern || s.chosen.id == "wordhist"
    in
    section [ class "console", attribute "aria-label" "Terminal" ]
        [ div [ class "bar" ]
            [ span [] [ node "i" [] [], text " Simulated Bash" ]
            , span [ id "engine" ]
                [ text
                    (if s.plain then
                        "Text mode"

                     else
                        "Local preview"
                    )
                ]
            , span [ id "status", attribute "role" "status" ] [ text status ]
            ]
        , div [ class "screen" ]
            [ node "ghostty-output"
                [ id "tty"
                , attribute "aria-hidden" "true"
                , attribute "inert" ""
                , attribute "data-transcript"
                    (if graphic || s.plain then
                        ""

                     else
                        transcript
                    )
                , on "unavailable" (D.succeed TextMode)
                ]
                []
            , pre [ id "result", attribute "role" "status", A.classList [ ( "graphic", graphic ) ] ] [ text transcript ]
            ]
        , Html.map Command (Prompt.view s.history)
        ]


choices : Session -> List Group -> Html Msg
choices s groups =
    let
        item : Example -> Html Msg
        item e =
            a
                (href (hash e)
                    :: (if s.chosen.id == e.id then
                            [ attribute "aria-current" "true" ]

                        else
                            []
                       )
                )
                [ code [] [ text e.tool ], span [] [ text e.label ] ]

        tools : String
        tools =
            s.examples |> List.map .tool |> Set.fromList |> Set.size |> String.fromInt
    in
    section [ id "examples" ]
        [ div [ class "row" ]
            [ h2 [] [ text "Explore ", code [] [ text "bin/" ] ]
            , span [ class "fine" ] [ text (tools ++ " tools · " ++ String.fromInt (List.length s.examples) ++ " examples") ]
            ]
        , p [ class "fine" ] [ text "Only the listed commands and options run here. Edits stay in this tab until you reload." ]
        , div [ id "choices" ] (List.map (\( name, items ) -> div [] (h3 [] [ text name ] :: List.map item items)) groups)
        ]


playground : Session -> Html Msg
playground s =
    let
        groups : List Group
        groups =
            List.foldr group [] s.examples
    in
    div [ id "app" ]
        [ section [ id "workbench" ]
            [ div [ class "row heading" ]
                [ h2 [] [ text "Command playground" ]
                , a [ class "browse", href "#examples" ] [ text ("Browse " ++ String.fromInt (List.length s.examples) ++ " examples ↓") ]
                ]
            , div [ class "toolbar" ]
                [ picker s.chosen groups
                , pager s
                , button [ id "reset", onClick Reset ] [ span [ attribute "aria-hidden" "true" ] [ text "↺" ], text " Reset sample" ]
                ]
            , p [ id "hint" ] [ text s.chosen.hint ]
            , div [ class "panes" ] [ editor s, console s ]
            , div [ class "row under" ]
                [ span [ id "help" ] [ text "Edits run instantly. Enter a command, a tool name or ", code [] [ text "help" ], text "." ]
                , a [ id "source", href ("https://github.com/pmarreck/dotfiles/blob/master/bin/" ++ s.chosen.tool) ] [ text "View source ↗" ]
                ]
            ]
        , choices s groups
        ]
