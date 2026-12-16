module FetchTest exposing (suite)

import Debug
import Expect
import Fetch
import Json.Decode as Decode
import Json.Encode as Encode
import Test exposing (Test, describe, test)


baseRequest : Fetch.Request
baseRequest =
    { method = "GET"
    , url = "https://example.test/api/user"
    , headers = [ ( "Accept", "application/json" ) ]
    , body = Fetch.NoBody
    , responseType = Fetch.ExpectJson
    , timeoutMs = Just 5000
    , credentials = Fetch.SameOriginCredentials
    , cache = Fetch.DefaultCache
    , redirect = Fetch.FollowRedirect
    , tag = Encode.string "basic"
    }


encodedString : Int -> Fetch.Request -> String
encodedString id req =
    Encode.encode 0 (Fetch.encodeRequest id req)


suite : Test
suite =
    describe "Fetch"
        [ describe "encodeRequest"
            [ test "basic: matches the shared fixture shape (tests/fixtures/request-basic.json)" <|
                \_ ->
                    encodedString 1 baseRequest
                        |> Expect.equal "{\"kind\":\"request\",\"v\":1,\"id\":1,\"tag\":\"basic\",\"method\":\"GET\",\"url\":\"https://example.test/api/user\",\"headers\":[[\"Accept\",\"application/json\"]],\"body\":{\"kind\":\"none\"},\"responseType\":\"json\",\"timeoutMs\":5000,\"credentials\":\"same-origin\",\"cache\":\"default\",\"redirect\":\"follow\"}"
            , test "post-json: body kinds and option fields are encoded as strings" <|
                \_ ->
                    encodedString 2
                        { baseRequest
                            | method = "POST"
                            , url = "https://example.test/api/items"
                            , body = Fetch.JsonBody (Encode.object [ ( "name", Encode.string "elm" ), ( "count", Encode.int 1 ) ])
                            , responseType = Fetch.ExpectText
                            , timeoutMs = Nothing
                            , credentials = Fetch.IncludeCredentials
                            , cache = Fetch.NoStoreCache
                            , redirect = Fetch.ManualRedirect
                            , tag = Encode.string "post-json"
                        }
                        |> Expect.equal "{\"kind\":\"request\",\"v\":1,\"id\":2,\"tag\":\"post-json\",\"method\":\"POST\",\"url\":\"https://example.test/api/items\",\"headers\":[[\"Accept\",\"application/json\"]],\"body\":{\"kind\":\"json\",\"json\":{\"name\":\"elm\",\"count\":1}},\"responseType\":\"text\",\"timeoutMs\":null,\"credentials\":\"include\",\"cache\":\"no-store\",\"redirect\":\"manual\"}"
            , test "form: a urlencoded body encodes its fields as pairs" <|
                \_ ->
                    encodedString 5
                        { baseRequest
                            | method = "POST"
                            , url = "https://example.test/api/form"
                            , body = Fetch.UrlEncodedBody [ ( "name", "elm" ), ( "kind", "demo app" ) ]
                            , tag = Encode.string "form"
                        }
                        |> Expect.equal "{\"kind\":\"request\",\"v\":1,\"id\":5,\"tag\":\"form\",\"method\":\"POST\",\"url\":\"https://example.test/api/form\",\"headers\":[[\"Accept\",\"application/json\"]],\"body\":{\"kind\":\"form\",\"fields\":[[\"name\",\"elm\"],[\"kind\",\"demo app\"]]},\"responseType\":\"json\",\"timeoutMs\":5000,\"credentials\":\"same-origin\",\"cache\":\"default\",\"redirect\":\"follow\"}"
            , test "bytes: a base64 body and every cache mode name" <|
                \_ ->
                    let
                        cacheNameOf mode pattern =
                            String.contains pattern
                                (Encode.encode 0
                                    (Fetch.encodeRequest 3 { baseRequest | cache = mode, body = Fetch.Base64Body "AAEC+vv/", responseType = Fetch.ExpectBytes, tag = Encode.null })
                                )
                    in
                    Expect.all
                        [ \_ -> cacheNameOf Fetch.DefaultCache "\"cache\":\"default\"" |> Expect.equal True
                        , \_ -> cacheNameOf Fetch.NoStoreCache "\"cache\":\"no-store\"" |> Expect.equal True
                        , \_ -> cacheNameOf Fetch.ReloadCache "\"cache\":\"reload\"" |> Expect.equal True
                        , \_ -> cacheNameOf Fetch.NoCache "\"cache\":\"no-cache\"" |> Expect.equal True
                        , \_ -> cacheNameOf Fetch.ForceCache "\"cache\":\"force-cache\"" |> Expect.equal True
                        , \_ -> cacheNameOf Fetch.OnlyIfCachedCache "\"cache\":\"only-if-cached\"" |> Expect.equal True
                        ]
                        ()
            ]
        , describe "decodeOutcome"
            [ test "a response envelope becomes an Ok outcome with the tag carried over" <|
                \_ ->
                    let
                        outcome =
                            Fetch.decodeOutcome
                                (Encode.object
                                    [ ( "id", Encode.int 7 )
                                    , ( "tag", Encode.string "basic" )
                                    , ( "outcome", Encode.string "response" )
                                    , ( "status", Encode.int 200 )
                                    , ( "statusText", Encode.string "OK" )
                                    , ( "headers", Encode.list identity [ Encode.list Encode.string [ "content-type", "application/json" ] ] )
                                    , ( "body", Encode.string "{}" )
                                    , ( "url", Encode.string "https://example.test/api/user" )
                                    , ( "redirected", Encode.bool True )
                                    ]
                                )
                    in
                    Expect.all
                        [ \o -> o.id |> Expect.equal 7
                        , \o -> Encode.encode 0 o.tag |> Expect.equal "\"basic\""
                        , \o ->
                            o.result
                                |> Expect.equal
                                    (Ok
                                        { status = 200
                                        , statusText = "OK"
                                        , headers = [ ( "content-type", "application/json" ) ]
                                        , body = "{}"
                                        , url = "https://example.test/api/user"
                                        , redirected = True
                                        }
                                    )
                        ]
                        outcome
            , test "a response envelope from an older runtime decodes with default metadata" <|
                \_ ->
                    (Fetch.decodeOutcome
                        (Encode.object
                            [ ( "id", Encode.int 9 )
                            , ( "tag", Encode.null )
                            , ( "outcome", Encode.string "response" )
                            , ( "status", Encode.int 404 )
                            , ( "statusText", Encode.string "Not Found" )
                            , ( "headers", Encode.list identity [] )
                            , ( "body", Encode.string "" )
                            ]
                        )
                    ).result
                        |> Expect.equal
                            (Ok
                                { status = 404
                                , statusText = "Not Found"
                                , headers = []
                                , body = ""
                                , url = ""
                                , redirected = False
                                }
                            )
            , test "failure envelopes map to their error kinds" <|
                \_ ->
                    let
                        failure kind message =
                            (Fetch.decodeOutcome
                                (Encode.object
                                    [ ( "id", Encode.int 8 )
                                    , ( "tag", Encode.null )
                                    , ( "outcome", Encode.string "failure" )
                                    , ( "errorKind", Encode.string kind )
                                    , ( "message", Encode.string message )
                                    ]
                                )
                            ).result
                    in
                    Expect.all
                        [ \_ -> failure "timeout" "t" |> Expect.equal (Err Fetch.Timeout)
                        , \_ -> failure "abort" "a" |> Expect.equal (Err Fetch.Aborted)
                        , \_ -> failure "invalid" "bad" |> Expect.equal (Err (Fetch.InvalidInput "bad"))
                        , \_ -> failure "network" "down" |> Expect.equal (Err (Fetch.NetworkError "down"))
                        ]
                        ()
            , test "a malformed envelope becomes BadEnvelope" <|
                \_ ->
                    case (Fetch.decodeOutcome (Encode.string "not an envelope")).result of
                        Err (Fetch.BadEnvelope _) ->
                            Expect.pass

                        other ->
                            Expect.fail ("expected BadEnvelope, got " ++ Debug.toString other)
            ]
        ]
