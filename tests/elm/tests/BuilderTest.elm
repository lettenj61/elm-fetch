module BuilderTest exposing (suite)

import Expect
import Fetch
import Fetch.Builder as Builder
import Json.Encode as Encode
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Fetch.Builder"
        [ test "get applies the documented defaults" <|
            \_ ->
                Builder.get "https://example.test/api/user"
                    |> Expect.equal
                        { method = "GET"
                        , url = "https://example.test/api/user"
                        , headers = []
                        , body = Fetch.NoBody
                        , responseType = Fetch.ExpectText
                        , timeoutMs = Nothing
                        , credentials = Fetch.SameOriginCredentials
                        , cache = Fetch.DefaultCache
                        , redirect = Fetch.FollowRedirect
                        , tag = Encode.null
                        }
        , test "method helpers set the method and the body" <|
            \_ ->
                Expect.all
                    [ \_ -> (Builder.post "https://example.test/" (Fetch.TextBody "hi")).method |> Expect.equal "POST"
                    , \_ -> (Builder.post "https://example.test/" (Fetch.TextBody "hi")).body |> Expect.equal (Fetch.TextBody "hi")
                    , \_ -> (Builder.put "https://example.test/" Fetch.NoBody).method |> Expect.equal "PUT"
                    , \_ -> (Builder.patch "https://example.test/" Fetch.NoBody).method |> Expect.equal "PATCH"
                    , \_ -> (Builder.delete "https://example.test/").method |> Expect.equal "DELETE"
                    , \_ -> (Builder.request "HEAD" "https://example.test/").method |> Expect.equal "HEAD"
                    ]
                    ()
        , test "withHeader appends and withHeaders replaces" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        (Builder.get "https://example.test/"
                            |> Builder.withHeader "Accept" "application/json"
                            |> Builder.withHeader "X-Demo" "elm"
                        ).headers
                            |> Expect.equal [ ( "Accept", "application/json" ), ( "X-Demo", "elm" ) ]
                    , \_ ->
                        (Builder.get "https://example.test/"
                            |> Builder.withHeader "Accept" "application/json"
                            |> Builder.withHeaders [ ( "X-Only", "1" ) ]
                        ).headers
                            |> Expect.equal [ ( "X-Only", "1" ) ]
                    ]
                    ()
        , test "overrides compose in a pipeline" <|
            \_ ->
                (Builder.get "https://example.test/api/user"
                    |> Builder.withHeader "Accept" "application/json"
                    |> Builder.expectJson
                    |> Builder.withTimeout (Just 5000)
                    |> Builder.withCredentials Fetch.IncludeCredentials
                    |> Builder.withCache Fetch.NoStoreCache
                    |> Builder.withRedirect Fetch.ManualRedirect
                    |> Builder.withTag (Encode.string "user")
                )
                    |> Expect.equal
                        { method = "GET"
                        , url = "https://example.test/api/user"
                        , headers = [ ( "Accept", "application/json" ) ]
                        , body = Fetch.NoBody
                        , responseType = Fetch.ExpectJson
                        , timeoutMs = Just 5000
                        , credentials = Fetch.IncludeCredentials
                        , cache = Fetch.NoStoreCache
                        , redirect = Fetch.ManualRedirect
                        , tag = Encode.string "user"
                        }
        , test "withBaseUrl joins base and path with one slash" <|
            \_ ->
                Expect.all
                    [ \_ -> (Builder.get "/users" |> Builder.withBaseUrl "https://api.example.test/v1/").url |> Expect.equal "https://api.example.test/v1/users"
                    , \_ -> (Builder.get "users" |> Builder.withBaseUrl "https://api.example.test/v1").url |> Expect.equal "https://api.example.test/v1/users"
                    , \_ -> (Builder.get "https://other.example.test/x" |> Builder.withBaseUrl "https://api.example.test/v1").url |> Expect.equal "https://other.example.test/x"
                    , \_ -> (Builder.get "/users" |> Builder.withBaseUrl "").url |> Expect.equal "/users"
                    ]
                    ()
        , test "withParams percent-encodes and merges with an existing query" <|
            \_ ->
                Expect.all
                    [ \_ -> (Builder.get "https://example.test/get" |> Builder.withParams [ ( "lang", "ja" ), ( "q", "a b" ) ]).url |> Expect.equal "https://example.test/get?lang=ja&q=a%20b"
                    , \_ -> (Builder.get "https://example.test/get?x=1" |> Builder.withParam "y" "2").url |> Expect.equal "https://example.test/get?x=1&y=2"
                    , \_ -> (Builder.get "https://example.test/" |> Builder.withParam "a&b" "c=d").url |> Expect.equal "https://example.test/?a%26b=c%3Dd"
                    , \_ -> (Builder.get "https://example.test/" |> Builder.withParam "word" "あ").url |> Expect.equal "https://example.test/?word=%E3%81%82"
                    , \_ -> (Builder.get "https://example.test/" |> Builder.withParams []).url |> Expect.equal "https://example.test/"
                    ]
                    ()
        , test "a built request encodes to the same envelope as the literal form" <|
            \_ ->
                Builder.get "https://example.test/api/user"
                    |> Builder.withHeader "Accept" "application/json"
                    |> Builder.expectJson
                    |> Builder.withTimeout (Just 5000)
                    |> Builder.withTag (Encode.string "basic")
                    |> Fetch.encodeRequest 1
                    |> Encode.encode 0
                    |> Expect.equal "{\"kind\":\"request\",\"v\":1,\"id\":1,\"tag\":\"basic\",\"method\":\"GET\",\"url\":\"https://example.test/api/user\",\"headers\":[[\"Accept\",\"application/json\"]],\"body\":{\"kind\":\"none\"},\"responseType\":\"json\",\"timeoutMs\":5000,\"credentials\":\"same-origin\",\"cache\":\"default\",\"redirect\":\"follow\"}"
        ]
