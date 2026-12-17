module Main exposing (main)

{-| httpbin demo: exercises the current elm-fetch API (v0.2) against
<https://httpbin.org>. Everything on this page is built only from the
existing `Fetch` module: no library additions were made for this demo.

Scenarios that the current API cannot express are listed at the bottom
of the page instead of being faked. That list is the input for the
next design round.

-}

import Browser
import Dict exposing (Dict)
import Fetch
import Fetch.Builder as Builder
import Html exposing (Html, button, div, h1, h2, input, li, p, pre, span, text, ul)
import Html.Attributes exposing (disabled, style, value)
import Html.Events exposing (onClick, onInput)
import Json.Decode as Decode
import Json.Encode as Encode
import Task
import Time


main : Program () Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Fetch.subscriptions FetchDone
        }



-- MODEL


type alias Pending =
    { title : String
    , startedAt : Int
    }


type alias LastResult =
    { title : String
    , statusLine : String
    , headers : List ( String, String )
    , body : String
    , bodyNote : String
    }


type alias Model =
    { baseUrl : String
    , nextId : Int
    , pending : Dict Int Pending
    , awaiting : Maybe ( Fetch.Outcome, Pending )
    , last : Maybe LastResult
    , history : List String
    }


init : () -> ( Model, Cmd Msg )
init _ =
    ( { baseUrl = "https://httpbin.org"
      , nextId = 1
      , pending = Dict.empty
      , awaiting = Nothing
      , last = Nothing
      , history = []
      }
    , Cmd.none
    )



-- SCENARIOS


type alias Scenario =
    { key : String
    , title : String
    , note : String
    , request : String -> Fetch.Request
    }


baseRequest : Fetch.Request
baseRequest =
    { method = "GET"
    , url = ""
    , headers = [ ( "Accept", "application/json" ) ]
    , body = Fetch.NoBody
    , responseType = Fetch.ExpectJson
    , timeoutMs = Just 10000
    , credentials = Fetch.SameOriginCredentials
    , cache = Fetch.DefaultCache
    , redirect = Fetch.FollowRedirect
    , tag = Encode.null
    }


scenarios : List Scenario
scenarios =
    [ { key = "get"
      , title = "GET /get — query and custom header echo"
      , note = "The URL and query are built with Fetch.Builder (withBaseUrl and withParams); httpbin echoes them back."
      , request =
            \base ->
                Builder.get "/get"
                    |> Builder.withBaseUrl base
                    |> Builder.withParams [ ( "hello", "elm" ), ( "count", "1" ) ]
                    |> Builder.withHeader "Accept" "application/json"
                    |> Builder.withHeader "X-Demo" "elm-fetch"
                    |> Builder.expectJson
      }
    , { key = "post-json"
      , title = "POST /post — JSON body"
      , note = "JsonBody; the runtime fills in Content-Type: application/json."
      , request =
            \base ->
                { baseRequest
                    | method = "POST"
                    , url = base ++ "/post"
                    , body =
                        Fetch.JsonBody
                            (Encode.object
                                [ ( "hello", Encode.string "from Elm" )
                                , ( "count", Encode.int 1 )
                                ]
                            )
                }
      }
    , { key = "post-text"
      , title = "POST /post — text body"
      , note = "TextBody with an explicit Content-Type: text/plain header."
      , request =
            \base ->
                { baseRequest
                    | method = "POST"
                    , url = base ++ "/post"
                    , headers = [ ( "Content-Type", "text/plain" ) ]
                    , body = Fetch.TextBody "hello from elm-fetch"
                }
      }
    , { key = "put"
      , title = "PUT /put — JSON body"
      , note = "Same shape as POST; only the method string differs."
      , request =
            \base ->
                { baseRequest
                    | method = "PUT"
                    , url = base ++ "/put"
                    , body = Fetch.JsonBody (Encode.object [ ( "mode", Encode.string "replace" ) ])
                }
      }
    , { key = "delete"
      , title = "DELETE /delete"
      , note = "A method with no body."
      , request = \base -> { baseRequest | method = "DELETE", url = base ++ "/delete" }
      }
    , { key = "status-404"
      , title = "GET /status/404 — HTTP errors are responses"
      , note = "By design this arrives as Ok with status 404, not as an Error."
      , request =
            \base -> { baseRequest | url = base ++ "/status/404", responseType = Fetch.ExpectText }
      }
    , { key = "status-500"
      , title = "GET /status/500 — same, for a server error"
      , note = "Also Ok with status 500. Interpreting status codes is the app's job."
      , request =
            \base -> { baseRequest | url = base ++ "/status/500", responseType = Fetch.ExpectText }
      }
    , { key = "delay-timeout"
      , title = "GET /delay/3 with a 1000 ms timeout"
      , note = "Expected outcome: the Timeout error, after about one second."
      , request =
            \base -> { baseRequest | url = base ++ "/delay/3", timeoutMs = Just 1000 }
      }
    , { key = "delay-cancel"
      , title = "GET /delay/5 — cancel it yourself"
      , note = "No timeout. Use the Cancel button in the pending list; expected outcome: Aborted."
      , request =
            \base -> { baseRequest | url = base ++ "/delay/5", timeoutMs = Nothing }
      }
    , { key = "redirect"
      , title = "GET /redirect/2 — redirects are followed"
      , note = "fetch follows redirects by itself; only the final /get response is visible."
      , request = \base -> { baseRequest | url = base ++ "/redirect/2" }
      }
    , { key = "bytes"
      , title = "GET /bytes/64 — binary as base64"
      , note = "ExpectBytes: the body arrives as a base64 string (see the result panel)."
      , request =
            \base -> { baseRequest | url = base ++ "/bytes/64", responseType = Fetch.ExpectBytes }
      }
    , { key = "image"
      , title = "GET /image/png — a larger binary body"
      , note = "Also ExpectBytes. The panel shows the base64 length instead of the content."
      , request =
            \base -> { baseRequest | url = base ++ "/image/png", responseType = Fetch.ExpectBytes }
      }
    , { key = "bearer"
      , title = "GET /bearer — Authorization header by hand"
      , note = "There is no auth helper yet; the header is just a header."
      , request =
            \base ->
                { baseRequest
                    | url = base ++ "/bearer"
                    , headers = [ ( "Authorization", "Bearer demo-token-123" ) ]
                }
      }
    , { key = "basic-auth"
      , title = "GET /basic-auth/user/pass — Basic header by hand"
      , note = "The base64 for user:pass is encoded in Elm in this demo (see base64Encode)."
      , request =
            \base ->
                { baseRequest
                    | url = base ++ "/basic-auth/user/pass"
                    , headers = [ ( "Authorization", "Basic " ++ base64Encode "user:pass" ) ]
                }
      }
    , { key = "gzip"
      , title = "GET /gzip — transparent decompression"
      , note = "The browser decodes gzip before fetch sees the body; nothing to do in Elm."
      , request = \base -> { baseRequest | url = base ++ "/gzip" }
      }
    , { key = "form"
      , title = "POST /post — urlencoded form body"
      , note = "UrlEncodedBody fields are sent as application/x-www-form-urlencoded; httpbin echoes them under form."
      , request =
            \base ->
                { baseRequest
                    | method = "POST"
                    , url = base ++ "/post"
                    , body = Fetch.UrlEncodedBody [ ( "name", "elm" ), ( "kind", "form demo" ) ]
                }
      }
    ]


unsupported : List ( String, String )
unsupported =
    [ ( "Mode / referrer policy"
      , "Cache and redirect became Request fields in v0.3 step 1, but mode and referrerPolicy are still not exposed."
      )
    , ( "Multipart form posts (FormData with file parts)"
      , "UrlEncodedBody covers field-only forms since v0.3 step 3; file parts have no representation yet."
      )
    , ( "Streaming responses (/drip, /stream)"
      , "Outcomes carry one complete body; there is no chunk message in the protocol."
      )
    , ( "Real Bytes values in Elm"
      , "Binary bodies cross the port as base64 strings, so Bytes decoding needs an extra step the library does not provide."
      )
    ]



-- UPDATE


type Msg
    = EditBaseUrl String
    | Run Scenario
    | GotStartTime Scenario Time.Posix
    | Cancel Int
    | CancelAll
    | FetchDone Fetch.Outcome
    | GotFinishTime Time.Posix


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        EditBaseUrl url ->
            ( { model | baseUrl = url }, Cmd.none )

        Run scenario ->
            ( model, Task.perform (GotStartTime scenario) Time.now )

        GotStartTime scenario now ->
            let
                id =
                    model.nextId

                req =
                    scenario.request (trimTrailingSlash model.baseUrl)

                tagged =
                    { req | tag = Encode.string scenario.key }
            in
            ( { model
                | nextId = id + 1
                , pending =
                    Dict.insert id
                        { title = scenario.title, startedAt = Time.posixToMillis now }
                        model.pending
              }
            , Fetch.request id tagged
            )

        Cancel id ->
            ( model, Fetch.cancel id )

        CancelAll ->
            ( model, Cmd.batch (List.map Fetch.cancel (Dict.keys model.pending)) )

        FetchDone outcome ->
            case Dict.get outcome.id model.pending of
                Nothing ->
                    ( model, Cmd.none )

                Just pending ->
                    ( { model
                        | pending = Dict.remove outcome.id model.pending
                        , awaiting = Just ( outcome, pending )
                      }
                    , Task.perform GotFinishTime Time.now
                    )

        GotFinishTime now ->
            case model.awaiting of
                Nothing ->
                    ( model, Cmd.none )

                Just ( outcome, pending ) ->
                    let
                        elapsed =
                            Time.posixToMillis now - pending.startedAt

                        last =
                            toLastResult pending.title outcome

                        summary =
                            pending.title
                                ++ "  ->  "
                                ++ last.statusLine
                                ++ "  ("
                                ++ String.fromInt elapsed
                                ++ " ms)"
                    in
                    ( { model
                        | awaiting = Nothing
                        , last = Just last
                        , history = summary :: model.history
                      }
                    , Cmd.none
                    )


trimTrailingSlash : String -> String
trimTrailingSlash url =
    if String.endsWith "/" url then
        String.dropRight 1 url

    else
        url


toLastResult : String -> Fetch.Outcome -> LastResult
toLastResult title outcome =
    case outcome.result of
        Ok response ->
            { title = title
            , statusLine =
                String.fromInt response.status
                    ++ " "
                    ++ response.statusText
                    ++ (if response.redirected then
                            "  (redirected to " ++ response.url ++ ")"

                        else
                            ""
                       )
            , headers = response.headers
            , body = truncateBody response.body
            , bodyNote = bodyNote response.body
            }

        Err error ->
            { title = title
            , statusLine = "Error: " ++ errorToString error
            , headers = []
            , body = ""
            , bodyNote = ""
            }


truncateBody : String -> String
truncateBody body =
    if String.length body > 2000 then
        String.left 2000 body

    else
        body


bodyNote : String -> String
bodyNote body =
    if String.length body > 2000 then
        "Body truncated in this panel: " ++ String.fromInt (String.length body) ++ " characters in total."

    else
        "Body length: " ++ String.fromInt (String.length body) ++ " characters."


errorToString : Fetch.Error -> String
errorToString error =
    case error of
        Fetch.NetworkError message ->
            "NetworkError " ++ message

        Fetch.Timeout ->
            "Timeout"

        Fetch.Aborted ->
            "Aborted"

        Fetch.InvalidInput message ->
            "InvalidInput " ++ message

        Fetch.BadEnvelope message ->
            "BadEnvelope " ++ message



-- BASE64 (ASCII only, enough for a Basic-auth demo)


base64Encode : String -> String
base64Encode input =
    let
        codes =
            List.map Char.toCode (String.toList input)
    in
    encodeGroups codes


base64Alphabet : List Char
base64Alphabet =
    String.toList "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


encodeGroups : List Int -> String
encodeGroups codes =
    case codes of
        a :: b :: c :: rest ->
            String.fromList
                [ pick (a // 4)
                , pick (modBy 4 a * 16 + b // 16)
                , pick (modBy 16 b * 4 + c // 64)
                , pick (modBy 64 c)
                ]
                ++ encodeGroups rest

        [ a, b ] ->
            String.fromList
                [ pick (a // 4)
                , pick (modBy 4 a * 16 + b // 16)
                , pick (modBy 16 b * 4)
                , '='
                ]

        [ a ] ->
            String.fromList [ pick (a // 4), pick (modBy 4 a * 16), '=', '=' ]

        [] ->
            ""


pick : Int -> Char
pick index =
    base64Alphabet
        |> List.drop index
        |> List.head
        |> Maybe.withDefault '='



-- VIEW


view : Model -> Html Msg
view model =
    div [ style "font-family" "sans-serif", style "max-width" "880px", style "margin" "2em auto", style "padding" "0 1em" ]
        [ h1 [] [ text "elm-fetch httpbin demo" ]
        , p []
            [ text "Built only with the current Fetch API (v0.2). Base URL: "
            , input [ value model.baseUrl, onInput EditBaseUrl, style "width" "320px" ] []
            ]
        , h2 [] [ text "Scenarios" ]
        , div [] (List.map scenarioView scenarios)
        , h2 [] [ text "Pending" ]
        , pendingView model
        , h2 [] [ text "Last result" ]
        , lastView model.last
        , h2 [] [ text "History" ]
        , ul [] (List.map (\line -> li [] [ text line ]) model.history)
        , h2 [] [ text "Not expressible with the current API" ]
        , p [] [ text "These panels are deliberately not faked. Each one names the missing piece." ]
        , div [] (List.map unsupportedView unsupported)
        ]


scenarioView : Scenario -> Html Msg
scenarioView scenario =
    div [ style "border-top" "1px solid #ccc", style "padding" "0.5em 0" ]
        [ button [ onClick (Run scenario) ] [ text "Run" ]
        , span [ style "margin-left" "0.6em", style "font-weight" "bold" ] [ text scenario.title ]
        , div [ style "color" "#555" ] [ text scenario.note ]
        ]


pendingView : Model -> Html Msg
pendingView model =
    if Dict.isEmpty model.pending then
        p [] [ text "Nothing in flight." ]

    else
        div []
            [ ul []
                (List.map
                    (\( id, pending ) ->
                        li []
                            [ text ("#" ++ String.fromInt id ++ " " ++ pending.title ++ " ")
                            , button [ onClick (Cancel id) ] [ text "Cancel" ]
                            ]
                    )
                    (Dict.toList model.pending)
                )
            , button [ onClick CancelAll ] [ text "Cancel all" ]
            ]


lastView : Maybe LastResult -> Html Msg
lastView maybeLast =
    case maybeLast of
        Nothing ->
            p [] [ text "No result yet." ]

        Just last ->
            div []
                [ p [] [ text (last.title ++ "  ->  " ++ last.statusLine) ]
                , if List.isEmpty last.headers then
                    text ""

                  else
                    pre [] [ text (String.join "\n" (List.map (\( k, v ) -> k ++ ": " ++ v) last.headers)) ]
                , if String.isEmpty last.body then
                    text ""

                  else
                    pre [ style "white-space" "pre-wrap", style "border" "1px solid #ccc", style "padding" "0.6em" ]
                        [ text last.body ]
                , p [ style "color" "#555" ] [ text last.bodyNote ]
                ]


unsupportedView : ( String, String ) -> Html Msg
unsupportedView ( title, reason ) =
    div [ style "border-top" "1px solid #ccc", style "padding" "0.5em 0" ]
        [ button [ disabled True ] [ text "Run" ]
        , span [ style "margin-left" "0.6em", style "font-weight" "bold" ] [ text title ]
        , div [ style "color" "#555" ] [ text reason ]
        ]
