module Fetch.Builder exposing
    ( get, post, put, patch, delete, request
    , withHeader, withHeaders, withBody, withTimeout
    , withCredentials, withCache, withRedirect
    , withTag, expectText, expectJson, expectBytes
    , withBaseUrl, withParam, withParams
    )

{-| Build `Fetch.Request` values without writing the full record.

The defaults are: no headers, no body, `ExpectText`, no timeout,
`SameOriginCredentials`, `DefaultCache`, `FollowRedirect`, and a null tag.
Override only what a call site needs:

    Fetch.request id
        (Fetch.Builder.get url
            |> Fetch.Builder.withHeader "Accept" "application/json"
            |> Fetch.Builder.expectJson
            |> Fetch.Builder.withTag (Encode.string "user")
        )

This module is optional. Applications that only need the protocol can
copy Fetch.elm and Ports.elm and skip this file.

The URL helpers join a base URL and build query strings with
percent-encoding, so call sites do not concatenate URLs by hand:

    Fetch.Builder.get "/users"
        |> Fetch.Builder.withBaseUrl "https://api.example.test/v1"
        |> Fetch.Builder.withParams [ ( "lang", "ja" ), ( "q", "a b" ) ]
    -- url is "https://api.example.test/v1/users?lang=ja&q=a%20b"


-}

import Fetch
import Json.Encode as Encode


{-| A request with the given method and URL, and every other field at
its default.
-}
request : String -> String -> Fetch.Request
request method url =
    { method = method
    , url = url
    , headers = []
    , body = Fetch.NoBody
    , responseType = Fetch.ExpectText
    , timeoutMs = Nothing
    , credentials = Fetch.SameOriginCredentials
    , cache = Fetch.DefaultCache
    , redirect = Fetch.FollowRedirect
    , tag = Encode.null
    }


{-| A GET request. -}
get : String -> Fetch.Request
get url =
    request "GET" url


{-| A POST request with the given body. -}
post : String -> Fetch.Body -> Fetch.Request
post url body =
    request "POST" url |> withBody body


{-| A PUT request with the given body. -}
put : String -> Fetch.Body -> Fetch.Request
put url body =
    request "PUT" url |> withBody body


{-| A PATCH request with the given body. -}
patch : String -> Fetch.Body -> Fetch.Request
patch url body =
    request "PATCH" url |> withBody body


{-| A DELETE request. -}
delete : String -> Fetch.Request
delete url =
    request "DELETE" url


{-| Add one header. Existing headers are kept; use `withHeaders` to
replace the whole list.
-}
withHeader : String -> String -> Fetch.Request -> Fetch.Request
withHeader key value req =
    { req | headers = req.headers ++ [ ( key, value ) ] }


{-| Replace the whole header list. -}
withHeaders : List ( String, String ) -> Fetch.Request -> Fetch.Request
withHeaders headers req =
    { req | headers = headers }


{-| Set the body. -}
withBody : Fetch.Body -> Fetch.Request -> Fetch.Request
withBody body req =
    { req | body = body }


{-| Set the timeout in milliseconds, or clear it with Nothing. -}
withTimeout : Maybe Int -> Fetch.Request -> Fetch.Request
withTimeout timeoutMs req =
    { req | timeoutMs = timeoutMs }


{-| Set how credentials are sent. -}
withCredentials : Fetch.Credentials -> Fetch.Request -> Fetch.Request
withCredentials credentials req =
    { req | credentials = credentials }


{-| Set the cache mode. -}
withCache : Fetch.CacheMode -> Fetch.Request -> Fetch.Request
withCache cache req =
    { req | cache = cache }


{-| Set the redirect mode. -}
withRedirect : Fetch.RedirectMode -> Fetch.Request -> Fetch.Request
withRedirect redirect req =
    { req | redirect = redirect }


{-| Set the tag carried over to the outcome. -}
withTag : Encode.Value -> Fetch.Request -> Fetch.Request
withTag tag req =
    { req | tag = tag }


{-| Read the response body as text. -}
expectText : Fetch.Request -> Fetch.Request
expectText req =
    { req | responseType = Fetch.ExpectText }


{-| Read the response body as text, marking that the application will
decode it as JSON.
-}
expectJson : Fetch.Request -> Fetch.Request
expectJson req =
    { req | responseType = Fetch.ExpectJson }


{-| Read the response body as bytes, delivered as a base64 string. -}
expectBytes : Fetch.Request -> Fetch.Request
expectBytes req =
    { req | responseType = Fetch.ExpectBytes }


-- URL HELPERS


{-| Join a base URL with the request URL. An absolute request URL
(starting with http:// or https://) is left unchanged. A single slash
separates the two parts regardless of trailing or leading slashes.
-}
withBaseUrl : String -> Fetch.Request -> Fetch.Request
withBaseUrl base req =
    { req | url = joinUrl base req.url }


joinUrl : String -> String -> String
joinUrl base url =
    if String.startsWith "http://" url || String.startsWith "https://" url then
        url

    else
        let
            trimmedBase =
                stripTrailingSlashes base
        in
        if trimmedBase == "" then
            url

        else if String.startsWith "/" url then
            trimmedBase ++ url

        else
            trimmedBase ++ "/" ++ url


stripTrailingSlashes : String -> String
stripTrailingSlashes str =
    if String.endsWith "/" str then
        stripTrailingSlashes (String.dropRight 1 str)

    else
        str


{-| Add one query parameter. The key and value are percent-encoded. -}
withParam : String -> String -> Fetch.Request -> Fetch.Request
withParam key value req =
    withParams [ ( key, value ) ] req


{-| Add query parameters, after any query string the URL already has. -}
withParams : List ( String, String ) -> Fetch.Request -> Fetch.Request
withParams params req =
    { req | url = addParams params req.url }


addParams : List ( String, String ) -> String -> String
addParams params url =
    case params of
        [] ->
            url

        _ ->
            let
                separator =
                    if String.contains "?" url then
                        "&"

                    else
                        "?"

                query =
                    params
                        |> List.map (\( key, value ) -> percentEncode key ++ "=" ++ percentEncode value)
                        |> String.join "&"
            in
            url ++ separator ++ query


{-| Percent-encode one query component. Unreserved characters
(A-Z, a-z, 0-9, and - _ . ~) pass through; everything else becomes
UTF-8 %XX sequences. A space becomes %20.
-}
percentEncode : String -> String
percentEncode str =
    str
        |> String.toList
        |> List.concatMap encodeChar
        |> String.concat


encodeChar : Char -> List String
encodeChar char =
    if isUnreserved char then
        [ String.fromChar char ]

    else
        Char.toCode char
            |> utf8Bytes
            |> List.map (\byte -> "%" ++ hexByte byte)


isUnreserved : Char -> Bool
isUnreserved char =
    Char.isAlphaNum char
        || char == '-'
        || char == '_'
        || char == '.'
        || char == '~'


utf8Bytes : Int -> List Int
utf8Bytes code =
    if code < 0x80 then
        [ code ]

    else if code < 0x0800 then
        [ 0xC0 + (code // 64)
        , 0x80 + modBy 64 code
        ]

    else if code < 0x10000 then
        [ 0xE0 + (code // 4096)
        , 0x80 + modBy 64 (code // 64)
        , 0x80 + modBy 64 code
        ]

    else
        [ 0xF0 + (code // 262144)
        , 0x80 + modBy 64 (code // 4096)
        , 0x80 + modBy 64 (code // 64)
        , 0x80 + modBy 64 code
        ]


hexByte : Int -> String
hexByte byte =
    let
        digit n =
            if n < 10 then
                String.fromInt n

            else
                String.fromChar (Char.fromCode (Char.toCode 'A' + n - 10))
    in
    digit (byte // 16) ++ digit (modBy 16 byte)
