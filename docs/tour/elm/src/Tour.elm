module Tour exposing (Example, Input(..), Operation(..), Reply(..), catalog, contents, key, lines, reply, validate)

import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Set


type Input
    = File String
    | Arguments
    | Pattern


type alias Example =
    { id : String
    , tool : String
    , label : String
    , cmd : String
    , category : String
    , hint : String
    , seed : String
    , input : Input
    }


name : Decoder String
name =
    D.string
        |> D.andThen
            (\s ->
                if String.isEmpty s || not (String.all (\c -> Char.isAlphaNum c || List.member c [ '-', '_', '.' ]) s) then
                    D.fail "Invalid example name"

                else
                    D.succeed s
            )


kind : Decoder Input
kind =
    D.field "kind" D.string
        |> D.andThen
            (\s ->
                case s of
                    "file" ->
                        D.map File (D.field "path" name)

                    "arguments" ->
                        D.succeed Arguments

                    "pattern" ->
                        D.succeed Pattern

                    _ ->
                        D.fail "Invalid input kind"
            )


example : Decoder Example
example =
    D.map8 Example
        (D.field "id" name)
        (D.field "tool" name)
        (D.field "label" D.string)
        (D.field "cmd" D.string)
        (D.field "category" D.string)
        (D.field "hint" D.string)
        (D.field "seed" D.string)
        kind


catalog : Decoder ( Example, List Example )
catalog =
    D.list example
        |> D.andThen
            (\items ->
                case items of
                    [] ->
                        D.fail "Missing examples"

                    first :: _ ->
                        if Set.size (Set.fromList (List.map .id items)) == List.length items then
                            D.succeed ( first, items )

                        else
                            D.fail "Duplicate examples"
            )


key : Example -> String
key e =
    case e.input of
        File path ->
            "/" ++ path

        _ ->
            e.id


contents : Dict String String -> Example -> String
contents drafts e =
    Dict.get (key e) drafts |> Maybe.withDefault e.seed


lines : String -> Int
lines s =
    if String.isEmpty s then
        0

    else if String.endsWith "\n" s then
        List.length (String.indices "\n" s)

    else
        1 + List.length (String.indices "\n" s)


validate : Input -> String -> Result String String
validate input s =
    let
        printable : Char -> Bool
        printable c =
            c >= ' ' && c <= '~'
    in
    case input of
        File _ ->
            if String.length s > 1000 || not (String.all (\c -> c == '\n' || printable c) s) then
                Err "Use up to 1,000 printable ASCII characters and line breaks."

            else if lines s > 24 then
                Err "Use at most 24 lines."

            else
                Ok s

        _ ->
            if String.length s > 96 || not (String.all printable s) then
                Err "Use up to 96 printable ASCII characters."

            else
                Ok s


type Operation
    = Parse String
    | Run


type Reply
    = Parsed String (Maybe String)
    | Output String String
    | Problem String


reply : Operation -> Decoder Reply
reply action =
    D.field "tag" D.string
        |> D.andThen
            (\tag ->
                case ( action, tag ) of
                    ( Parse _, "parsed" ) ->
                        D.map2 Parsed (D.field "id" name) (D.field "value" (D.nullable D.string))

                    ( Run, "output" ) ->
                        D.map2 Output (D.field "cmd" D.string) (D.field "text" D.string)

                    ( _, "error" ) ->
                        D.map Problem (D.field "message" D.string)

                    _ ->
                        D.fail "Unexpected engine response"
            )
