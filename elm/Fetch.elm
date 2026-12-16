module Fetch exposing
    ( Body(..)
    , CacheMode(..)
    , Credentials(..)
    , Error(..)
    , Outcome
    , Request
    , Response
    , RedirectMode(..)
    , ResponseType(..)
    , cancel
    , decodeOutcome
    , encodeRequest
    , request
    , subscriptions
    )

import Json.Decode as Decode
import Json.Encode as Encode
import Ports


type ResponseType
    = ExpectText
    | ExpectJson
    | ExpectBytes


type Credentials
    = OmitCredentials
    | SameOriginCredentials
    | IncludeCredentials


type CacheMode
    = DefaultCache
    | NoStoreCache
    | ReloadCache
    | NoCache
    | ForceCache
    | OnlyIfCachedCache


type RedirectMode
    = FollowRedirect
    | ErrorOnRedirect
    | ManualRedirect


type Body
    = NoBody
    | TextBody String
    | JsonBody Encode.Value
    | Base64Body String
    | UrlEncodedBody (List ( String, String ))


type alias Request =
    { method : String
    , url : String
    , headers : List ( String, String )
    , body : Body
    , responseType : ResponseType
    , timeoutMs : Maybe Int
    , credentials : Credentials
    , cache : CacheMode
    , redirect : RedirectMode
    , tag : Encode.Value
    }


type alias Response =
    { status : Int
    , statusText : String
    , headers : List ( String, String )
    , body : String
    , url : String
    , redirected : Bool
    }


type Error
    = NetworkError String
    | Timeout
    | Aborted
    | InvalidInput String
    | BadEnvelope String


type alias Outcome =
    { id : Int
    , tag : Encode.Value
    , result : Result Error Response
    }


request : Int -> Request -> Cmd msg
request id req =
    Ports.fetchOut (encodeRequest id req)


cancel : Int -> Cmd msg
cancel id =
    Ports.fetchOut
        (Encode.object
            [ ( "kind", Encode.string "cancel" )
            , ( "id", Encode.int id )
            ]
        )


subscriptions : (Outcome -> msg) -> Sub msg
subscriptions toMsg =
    Ports.fetchIn (toMsg << decodeOutcome)


encodeRequest : Int -> Request -> Encode.Value
encodeRequest id req =
    Encode.object
        [ ( "kind", Encode.string "request" )
        , ( "v", Encode.int 1 )
        , ( "id", Encode.int id )
        , ( "tag", req.tag )
        , ( "method", Encode.string req.method )
        , ( "url", Encode.string req.url )
        , ( "headers", Encode.list encodeHeader req.headers )
        , ( "body", encodeBody req.body )
        , ( "responseType", Encode.string (responseTypeName req.responseType) )
        , ( "timeoutMs", Maybe.withDefault Encode.null (Maybe.map Encode.int req.timeoutMs) )
        , ( "credentials", Encode.string (credentialsName req.credentials) )
        , ( "cache", Encode.string (cacheName req.cache) )
        , ( "redirect", Encode.string (redirectName req.redirect) )
        ]


encodeHeader : ( String, String ) -> Encode.Value
encodeHeader ( key, value ) =
    Encode.list Encode.string [ key, value ]


encodeBody : Body -> Encode.Value
encodeBody body =
    case body of
        NoBody ->
            Encode.object [ ( "kind", Encode.string "none" ) ]

        TextBody text ->
            Encode.object
                [ ( "kind", Encode.string "text" )
                , ( "text", Encode.string text )
                ]

        JsonBody value ->
            Encode.object
                [ ( "kind", Encode.string "json" )
                , ( "json", value )
                ]

        Base64Body base64 ->
            Encode.object
                [ ( "kind", Encode.string "bytes" )
                , ( "base64", Encode.string base64 )
                ]

        UrlEncodedBody fields ->
            Encode.object
                [ ( "kind", Encode.string "form" )
                , ( "fields", Encode.list encodeHeader fields )
                ]


credentialsName : Credentials -> String
credentialsName credentials =
    case credentials of
        OmitCredentials ->
            "omit"

        SameOriginCredentials ->
            "same-origin"

        IncludeCredentials ->
            "include"


cacheName : CacheMode -> String
cacheName cache =
    case cache of
        DefaultCache ->
            "default"

        NoStoreCache ->
            "no-store"

        ReloadCache ->
            "reload"

        NoCache ->
            "no-cache"

        ForceCache ->
            "force-cache"

        OnlyIfCachedCache ->
            "only-if-cached"


redirectName : RedirectMode -> String
redirectName redirect =
    case redirect of
        FollowRedirect ->
            "follow"

        ErrorOnRedirect ->
            "error"

        ManualRedirect ->
            "manual"


responseTypeName : ResponseType -> String
responseTypeName responseType =
    case responseType of
        ExpectText ->
            "text"

        ExpectJson ->
            "json"

        ExpectBytes ->
            "bytes"


decodeOutcome : Encode.Value -> Outcome
decodeOutcome value =
    case Decode.decodeValue outcomeDecoder value of
        Ok outcome ->
            outcome

        Err err ->
            { id = -1
            , tag = Encode.null
            , result = Err (BadEnvelope (Decode.errorToString err))
            }


outcomeDecoder : Decode.Decoder Outcome
outcomeDecoder =
    Decode.map3 Outcome
        (Decode.field "id" Decode.int)
        (Decode.field "tag" Decode.value)
        resultDecoder


resultDecoder : Decode.Decoder (Result Error Response)
resultDecoder =
    Decode.field "outcome" Decode.string
        |> Decode.andThen
            (\kind ->
                case kind of
                    "response" ->
                        Decode.map Ok responseDecoder

                    _ ->
                        Decode.map Err errorDecoder
            )


responseDecoder : Decode.Decoder Response
responseDecoder =
    Decode.map6 Response
        (Decode.field "status" Decode.int)
        (Decode.field "statusText" Decode.string)
        (Decode.field "headers" (Decode.list (Decode.map2 Tuple.pair (Decode.index 0 Decode.string) (Decode.index 1 Decode.string))))
        (Decode.field "body" Decode.string)
        (optionalField "url" Decode.string "")
        (optionalField "redirected" Decode.bool False)


optionalField : String -> Decode.Decoder a -> a -> Decode.Decoder a
optionalField name decoder fallback =
    Decode.oneOf
        [ Decode.field name decoder
        , Decode.succeed fallback
        ]


errorDecoder : Decode.Decoder Error
errorDecoder =
    Decode.map2
        (\kind message ->
            case kind of
                "timeout" ->
                    Timeout

                "abort" ->
                    Aborted

                "invalid" ->
                    InvalidInput message

                _ ->
                    NetworkError message
        )
        (Decode.field "errorKind" Decode.string)
        (Decode.field "message" Decode.string)
