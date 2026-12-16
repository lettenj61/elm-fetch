module Fetch.Builder exposing
    ( get, post, put, patch, delete, request
    , withHeader, withHeaders, withBody, withTimeout
    , withCredentials, withCache, withRedirect
    , withTag, expectText, expectJson, expectBytes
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
