# Design of a Port Library for Using fetch in Full from Elm

Version: 0.2 (design stage. Reflects the issues found while verifying the code examples by execution. The Elm code examples are verified to compile with elm 0.19.1)
Target: Elm 0.19, the browser WHATWG Fetch API

## 1. Overview

This document describes the design of reusable effect code that lets an Elm application use the browser's fetch, down to the fine details of its control. The deliverable is not an ordinary Elm package: it is a set of modules meant to be embedded into an application's source tree, together with a small JavaScript runtime.

Elm's standard elm/http is built on XMLHttpRequest and differs from fetch in the following respects. A request cannot be aborted through an AbortController. The details of requests and responses, such as the credentials and cache policies and the handling of redirects, cannot be specified individually. Response bodies cannot be read as a stream. The kinds of body are also fixed to a limited range centered on strings, JSON, and byte sequences. An application that needs any of these currently has to design its own ports and rewrite the JavaScript wiring every time. This library aims to design that wiring correctly once, and to fix it in a reusable form. The scope of this version covers control over the method, headers, body, timeout, cancellation, and the kind of response body, plus individual specification of credentials, cache, and redirect; FormData and response streaming are future extensions listed in section 13. The word "in full" in the title refers to the final form as a goal, including those extensions.

## 2. Constraints Taken as Premises

The design starts from the following constraints.

First, a module containing ports cannot be published as an Elm package. Port declarations must live on the application side, so the library is forced to split into a pure part and a thin layer that is copied into the application side.

Second, the only values that can cross a port are values in a JSON-like shape; references such as functions, DOM objects, and AbortController cannot cross. JavaScript-side objects must be handled indirectly, through identifiers.

Third, an Elm Cmd has no continuation. At the moment a request is sent out, where its response should be delivered must be expressed on the value side.

Fourth, fetch's Promise is one-way asynchronous processing, and bridging it into the Elm world requires fixing, as a protocol, how correlation is taken, how failure is represented, and how cancellation propagates.

## 3. Design Goals and Non-Goals

The goals are as follows.

- The main features of fetch are usable from a typed Elm API. Body kinds cover strings, JSON, byte sequences, and urlencoded form fields, and cancellation and a timeout can be specified per request. FormData, meaning multipart bodies with file parts, is a future extension
- No implicit state is held on the Elm side. Using the library does not constrain the shape of the application's Model
- The design does not force holding functions in the Model. Continuations are expressed as data
- The JavaScript runtime is small enough to be read and audited in full
- The communication protocol is explicit, and the Elm side and the JavaScript side can be tested independently

The non-goals are as follows.

- Obtaining upload progress. fetch has no means of obtaining upload progress, so this is out of scope
- Streaming reads of response bodies. This is a second-stage topic; this document only indicates the extension points of the protocol
- Compatibility with the semantics of elm/http. In particular, the semantics of treating HTTP error statuses as failures is not adopted. The reason is given in section 7

## 4. Overall Structure

There are four components.

- Ports.elm is the port module placed on the application side. It holds only the pair of fetchOut for outgoing values and fetchIn for incoming values
- Fetch.elm is the module that holds the type definitions, the encoding and decoding of envelopes, and the public functions for requests, cancellation, and subscriptions. It is copied into the application's source and used there. Because it consists only of pure computation, the parts that could become a package in the future are gathered inside it
- fetch-runtime.js is the JavaScript-side runtime. It interprets envelopes, executes fetch, manages cancellation, and sends results back
- The application itself defines its own data type representing the intent of a request, and writes the dispatch of completions as ordinary case analysis in update

The flow of processing is as follows. When the application calls Fetch.request, the request is encoded as an envelope and reaches the runtime through fetchOut. The runtime executes fetch and sends the result to fetchIn as a response envelope. Fetch.subscriptions decodes the envelope into an Outcome and delivers it as an application message. The application reconstructs the intent from the tag contained in the Outcome and dispatches the processing.

This structure is isomorphic to the design of elm-port-funnel, in which an application lets multiple effect modules ride on a single pair of ports; this library is positioned as its fetch-specific concretization.

## 5. Communication Protocol

Only envelopes of JSON values travel between the Elm side and the JavaScript side. The protocol is this library's stable boundary, and the implementations on both sides can be replaced independently against it.

### 5.1 Outgoing Envelopes

Outgoing envelopes are distinguished by the kind field.

A request envelope has the following fields.

- kind: the string "request"
- v: the protocol version number. An integer, 1 in this version. An envelope without it is treated as one from before versioning was introduced, and missing fields are interpreted with their defaults. An envelope whose version number the runtime does not know is returned as a failure of classification invalid
- id: the identifier of the request. An integer. Issuing ids is the application's responsibility, and the library does not check for duplicates
- tag: an arbitrary JSON value. The runtime does not interpret its contents and copies it unchanged into the response envelope
- method: the string of the HTTP method
- url: the string of the request destination
- headers: an array of key-value pairs
- body: a discriminated object for the body. Its kind is one of "none", "text", "json", "bytes", or "form", and it holds the substance of the body in the corresponding field. Byte sequences are carried as base64 strings, and a form holds its fields as an array of name and value pairs
- responseType: one of "text", "json", or "bytes". Specifies how the response body is read
- timeoutMs: the timeout in milliseconds. When null, there is no limit
- credentials: one of "omit", "same-origin", or "include". When missing, it is interpreted as "same-origin", the browser default
- cache: one of "default", "no-store", "reload", "no-cache", "force-cache", or "only-if-cached". When missing, it is interpreted as the browser default
- redirect: one of "follow", "error", or "manual". When missing, it is interpreted as "follow", the browser default

A cancellation envelope has kind "cancel" and holds the id it targets.

### 5.2 Incoming Envelopes

An incoming envelope has the following fields.

- id: the identifier of the corresponding request
- tag: a copy of the tag passed with the request
- outcome: "response" or "failure"

When outcome is "response", the envelope holds status, statusText, headers, body, url, and redirected. url is the final URL after any redirects, and redirected says whether a redirect was followed. Both were added to protocol version 1 after step 1; the Elm decoder treats them as optional and falls back to an empty string and False, so envelopes from an older runtime still decode. The body is a base64 string when responseType is "bytes", and a string otherwise. When outcome is "failure", the envelope holds errorKind and message. errorKind is one of "network", "timeout", "abort", or "invalid". invalid represents an error in the request itself, such as a duplicate id, invalid base64, or a body specified for a method that cannot have one, and is distinguished from a communication failure.

### 5.3 Semantics of the Tag

The tag is the center of this design. The tag is a field for carrying, as a JSON value, the context that the originator of a request needs at completion time. The runtime treats the tag as an opaque value and neither interprets nor converts it. Continuations are therefore expressed as data, not as functions. The application encodes its own type representing intent into the tag, passes it along, and decodes it at completion time to dispatch. When an intent needs runtime data, for example when carrying over the identifier of an already-fetched resource, that value is included inside the tag.

With this approach, the Elm side does not need a table of pending requests. Correlation is complete with the pair of the copied tag and the id. The exception is cancellation: because cancellation needs the target's id, an application that wants to use cancellation keeps the in-flight ids in its own Model.

## 6. The Elm API

The public types and functions are as follows. Their full text is collected in the code examples in section 9.

- ResponseType represents how the response body is read. There are three: ExpectText, ExpectJson, and ExpectBytes. ExpectJson reads the body as a string, and interpretation as JSON is the application's responsibility. This is so that a decoding failure is not confused with a failure on the Fetch side
- Body represents the kind of request body. There are five: NoBody, TextBody, JsonBody, Base64Body, and UrlEncodedBody. UrlEncodedBody holds a list of field name and value pairs and is sent as application/x-www-form-urlencoded
- Request is the record specifying a request. It holds method, url, headers, body, responseType, timeoutMs, credentials, cache, redirect, and tag
- Credentials represents how credentials are sent. There are three: OmitCredentials, SameOriginCredentials, and IncludeCredentials
- CacheMode represents how the cache is treated. There are six: DefaultCache, NoStoreCache, ReloadCache, NoCache, ForceCache, and OnlyIfCachedCache
- RedirectMode represents how redirects are treated. There are three: FollowRedirect, ErrorOnRedirect, and ManualRedirect
- Response is the record of a response. It holds status, statusText, headers, body, url, and redirected
- Error is the classification of failures. There are five: NetworkError, Timeout, Aborted, InvalidInput, and BadEnvelope. InvalidInput represents errors on the requesting side, including duplicate ids. BadEnvelope is reserved for cases where the incoming envelope itself does not conform to the protocol
- Outcome is the notification of completion. It holds id, tag, and result, where result is a Result of Error or Response
- request takes an id and a Request and returns a Cmd
- cancel takes an id and returns a Cmd for cancellation
- subscriptions takes a function converting an Outcome into an application message and returns a Sub
- encodeRequest and decodeOutcome are not part of the main API, but are exposed for the tests in section 11. User code is not expected to call them directly

### The Builder Layer

Every field of a Request record must be given when a request is written as a record literal, which makes call sites verbose and makes adding a field to the record a breaking change for literal authors. The optional module Fetch.Builder builds requests from per-method helpers and override functions instead:

    Fetch.request id
        (Fetch.Builder.get url
            |> Fetch.Builder.withHeader "Accept" "application/json"
            |> Fetch.Builder.expectJson
            |> Fetch.Builder.withTag (Encode.string "user")
        )

The defaults are: no headers, no body, ExpectText, no timeout, SameOriginCredentials, DefaultCache, FollowRedirect, and a null tag. ExpectJson stays an explicit choice because the runtime currently treats it the same as ExpectText; it records intent at the call site. The builder is a separate module on purpose: applications that only need the protocol copy Ports.elm, Fetch.elm, and the runtime, and add Fetch/Builder.elm only when they want the convenience layer. The builder also carries the URL helpers: withBaseUrl joins a base URL with the request path (an absolute request URL wins), and withParam and withParams append percent-encoded query parameters, encoding keys and values as UTF-8 %XX sequences with %20 for a space.

## 7. Design Decisions and Their Rationale

### 7.1 Continuations Are Expressed as Tags, Not Functions

The alternative is an approach that keeps, in a pending table, a function generating the message for completion time. That approach makes the call site read more directly, but it means holding functions in the Model, which interacts badly with time-travel in the Elm debugger and also requires embedding component state into the application's Model. The tag approach, in exchange for the redundancy of adding one case to the intent type per call, can keep the Elm-side state at zero and can fold dispatch into ordinary case analysis in update. This library takes the tag approach as its foundation, and leaves room to layer the function approach on top as a convenience layer.

### 7.2 HTTP Error Statuses Are Not Failures

In the semantics of fetch, 404 and 500 are responses, and Promise rejection is limited to network failures and aborts. This library adopts those semantics as they are. Interpretation of status codes is the application's responsibility, and if the library folded them into failures, error handling that involves a response body could not be written.

### 7.3 Byte Sequences Are Carried as Base64

Values crossing a port have no direct representation of a byte sequence. Carrying them as an array of numbers is disadvantageous in both size and conversion cost, so a base64 string is adopted. The size grows by roughly thirty percent. This constraint means the library is not suited to transferring large binaries, and it is stated explicitly as a limitation.

### 7.4 Issuing IDs Is the Application's Responsibility

For the library to issue IDs, it would need either randomness or counting state. Randomness would bring the asynchrony of Cmd into completion handling, and state would invite the componentization avoided in 7.1. Keeping a monotonically increasing integer is a small burden for the application, and making issuance explicitly its responsibility keeps the whole simpler. An application that does not use cancellation does not need to be aware of IDs at all.

## 8. Specification of the JavaScript Runtime

The runtime's responsibilities are as follows.

- It subscribes to fetchOut and handles request execution and cancellation according to the envelope's kind
- For in-flight requests, it keeps a table mapping ids to AbortControllers. When a request completes, its entry is removed each time. Removal is limited to cases where the entry remaining in the table is identical to the one the runtime itself registered
- When a request arrives with the same id as one already in flight, it does not execute it and immediately returns a failure of classification invalid. This avoids the situation where, on a duplicate id, cancellation silently stops working
- When timeoutMs is specified, the request is aborted once the time limit elapses, and the failure classification is timeout. An ordinary abort is abort, and an exception during fetch execution is network
- Errors at the request assembly stage are returned with classification invalid. This covers failures to decode invalid base64, and specifying a body for a method that cannot have one
- The request body is assembled according to its kind. For bytes, the base64 is converted back to a byte sequence. For json, if Content-Type is not specified, "application/json" is filled in. For form, the fields become a URLSearchParams body, and the browser fills in the urlencoded Content-Type
- The response body is read according to responseType. For bytes, the byte sequence is converted to base64
- The result is sent to fetchIn as an incoming envelope. The tag copies the value from the request envelope unchanged
- credentials, cache, and redirect are validated and passed to the fetch arguments only when the envelope carries a value. A string outside the allowed set is returned as classification invalid, as an error at the assembly stage. An envelope missing the values is treated as one from before versioning was introduced, and left to the browser defaults
- When the envelope carries a v that differs from the version number the runtime knows, the request is not executed and is returned as a failure of classification invalid

The runtime is a single file, with a target size of 200 to 300 lines. It has no dependencies and is kept in a state where its full text can be audited.

## 9. Code Examples

### 9.1 The Port Module

Ports.elm, placed on the application side.

```elm
port module Ports exposing (fetchIn, fetchOut)

import Json.Encode as Encode


port fetchOut : Encode.Value -> Cmd msg


port fetchIn : (Encode.Value -> msg) -> Sub msg
```

### 9.2 Fetch.elm

The full text of Fetch.elm, which you copy into your source and use.

```elm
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
```

### 9.3 The JavaScript Runtime

The full text of fetch-runtime.js.

```js
export function attachFetch(app) {
  const controllers = new Map();

  const send = (value) => app.ports.fetchIn.send(value);

  app.ports.fetchOut.subscribe(async (msg) => {
    if (msg.kind === "cancel") {
      const controller = controllers.get(msg.id);
      if (controller) {
        controller.abort();
      }
      return;
    }
    if (msg.kind !== "request") {
      return;
    }
    if (controllers.has(msg.id)) {
      send({
        id: msg.id,
        tag: msg.tag,
        outcome: "failure",
        errorKind: "invalid",
        message: "Duplicate request id: " + msg.id,
      });
      return;
    }

    let init;
    try {
      if (msg.v !== undefined && msg.v !== 1) {
        throw new Error("Unsupported protocol version: " + msg.v);
      }
      const headers = msg.headers.slice();
      init = {
        method: msg.method,
        headers,
      };
      applyOption(init, "credentials", msg.credentials, ["omit", "same-origin", "include"]);
      applyOption(init, "cache", msg.cache, ["default", "no-store", "reload", "no-cache", "force-cache", "only-if-cached"]);
      applyOption(init, "redirect", msg.redirect, ["follow", "error", "manual"]);
      if (msg.body.kind === "text") {
        init.body = msg.body.text;
      } else if (msg.body.kind === "json") {
        init.body = JSON.stringify(msg.body.json);
        const hasContentType = headers.some(
          (pair) => String(pair[0]).toLowerCase() === "content-type",
        );
        if (!hasContentType) {
          headers.push(["Content-Type", "application/json"]);
        }
      } else if (msg.body.kind === "bytes") {
        init.body = base64ToBytes(msg.body.base64);
      } else if (msg.body.kind === "form") {
        init.body = new URLSearchParams(msg.body.fields);
      }
      if (
        init.body !== undefined &&
        (msg.method === "GET" || msg.method === "HEAD")
      ) {
        throw new Error("Request with GET/HEAD method cannot have a body.");
      }
    } catch (err) {
      send({
        id: msg.id,
        tag: msg.tag,
        outcome: "failure",
        errorKind: "invalid",
        message: String(err && err.message ? err.message : err),
      });
      return;
    }

    const controller = new AbortController();
    controllers.set(msg.id, controller);
    init.signal = controller.signal;
    let timedOut = false;
    let timer = null;
    if (typeof msg.timeoutMs === "number") {
      timer = setTimeout(() => {
        timedOut = true;
        controller.abort();
      }, msg.timeoutMs);
    }

    try {
      const res = await fetch(msg.url, init);
      let body;
      if (msg.responseType === "bytes") {
        body = bytesToBase64(new Uint8Array(await res.arrayBuffer()));
      } else {
        body = await res.text();
      }
      send({
        id: msg.id,
        tag: msg.tag,
        outcome: "response",
        status: res.status,
        statusText: res.statusText,
        headers: Array.from(res.headers.entries()),
        body,
        url: res.url,
        redirected: res.redirected,
      });
    } catch (err) {
      const failure = timedOut
        ? { errorKind: "timeout", message: "The request timed out." }
        : err && err.name === "AbortError"
          ? { errorKind: "abort", message: "The request was aborted." }
          : {
              errorKind: "network",
              message: String(err && err.message ? err.message : err),
            };
      send({ id: msg.id, tag: msg.tag, outcome: "failure", ...failure });
    } finally {
      if (timer !== null) {
        clearTimeout(timer);
      }
      if (controllers.get(msg.id) === controller) {
        controllers.delete(msg.id);
      }
    }
  });
}

function applyOption(init, field, value, allowed) {
  if (value === undefined || value === null) {
    return;
  }
  if (!allowed.includes(value)) {
    throw new Error("Invalid " + field + " value: " + value);
  }
  init[field] = value;
}

function base64ToBytes(b64) {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    bytes[i] = bin.charCodeAt(i);
  }
  return bytes;
}

function bytesToBase64(bytes) {
  let bin = "";
  const chunkSize = 0x8000;
  for (let i = 0; i < bytes.length; i += chunkSize) {
    bin += String.fromCharCode.apply(null, bytes.subarray(i, i + chunkSize));
  }
  return btoa(bin);
}
```

The wiring in the entry HTML is as follows.

```html
<div id="app"></div>
<script src="elm.js"></script>
<script type="module">
  import { attachFetch } from "./fetch-runtime.js";
  const app = Elm.Main.init({ node: document.getElementById("app") });
  attachFetch(app);
</script>
```

### 9.4 A Simple Usage Example

An application that fetches a user profile as JSON and can also cancel the request. A string is sufficient for the tag.

```elm
module Main exposing (main)

import Browser
import Fetch
import Html exposing (Html, button, div, text)
import Html.Events exposing (onClick)
import Json.Decode as Decode
import Json.Encode as Encode


main : Program () Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Fetch.subscriptions FetchDone
        }


type alias Model =
    { nextId : Int
    , pendingUser : Maybe Int
    , userName : Maybe String
    , message : String
    }


type Msg
    = LoadUser
    | CancelLoad
    | FetchDone Fetch.Outcome


init : () -> ( Model, Cmd Msg )
init _ =
    ( { nextId = 1
      , pendingUser = Nothing
      , userName = Nothing
      , message = "まだ読み込んでいません"
      }
    , Cmd.none
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        LoadUser ->
            if model.pendingUser /= Nothing then
                ( model, Cmd.none )

            else
                loadUser model

        CancelLoad ->
            case model.pendingUser of
                Just id ->
                    ( { model | pendingUser = Nothing, message = "中断しました" }
                    , Fetch.cancel id
                    )

                Nothing ->
                    ( model, Cmd.none )

        FetchDone outcome ->
            case model.pendingUser of
                Just id ->
                    if outcome.id == id then
                        case Decode.decodeValue Decode.string outcome.tag of
                            Ok "user" ->
                                ( applyUserOutcome outcome.result { model | pendingUser = Nothing }
                                , Cmd.none
                                )

                            _ ->
                                ( model, Cmd.none )

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )


loadUser : Model -> ( Model, Cmd Msg )
loadUser model =
    let
        id =
            model.nextId
    in
    ( { model | nextId = id + 1, pendingUser = Just id, message = "読み込み中です" }
    , Fetch.request id
        { method = "GET"
        , url = "/api/user.json"
        , headers = [ ( "Accept", "application/json" ) ]
        , body = Fetch.NoBody
        , responseType = Fetch.ExpectJson
        , timeoutMs = Just 5000
        , credentials = Fetch.SameOriginCredentials
        , cache = Fetch.DefaultCache
        , redirect = Fetch.FollowRedirect
        , tag = Encode.string "user"
        }
    )


applyUserOutcome : Result Fetch.Error Fetch.Response -> Model -> Model
applyUserOutcome result model =
    case result of
        Ok response ->
            case Decode.decodeString (Decode.field "name" Decode.string) response.body of
                Ok name ->
                    { model | userName = Just name, message = "読み込めました" }

                Err _ ->
                    { model | message = "応答の形が想定と違いました" }

        Err error ->
            { model | message = "失敗しました: " ++ errorToString error }


errorToString : Fetch.Error -> String
errorToString error =
    case error of
        Fetch.NetworkError message ->
            "通信エラー " ++ message

        Fetch.Timeout ->
            "時間切れ"

        Fetch.Aborted ->
            "中断"

        Fetch.InvalidInput message ->
            "要求の誤り " ++ message

        Fetch.BadEnvelope message ->
            "封筒の不整合 " ++ message


view : Model -> Html Msg
view model =
    div []
        [ button [ onClick LoadUser ] [ text "利用者を読み込む" ]
        , button [ onClick CancelLoad ] [ text "中断する" ]
        , div [] [ text model.message ]
        , div [] [ text ("名前: " ++ Maybe.withDefault "未取得" model.userName) ]
        ]
```

### 9.5 A Complex Usage Example: Joining Multiple Requests

An example in which, when a dashboard is displayed, the user, the settings, and the notifications are fetched in parallel, the fetch of repositories is chained from the completion of the user fetch, only the failed requests are retried, and everything can be cancelled at once. Fetch.elm and the runtime are used exactly as in 9.4. Here, intent is defined as a type, and the tag is given structure.

The definition and encoding of intent. ForRepos holds, inside the tag, the login name needed at completion time.

```elm
type LoadState a
    = NotAsked
    | Loading
    | Loaded a
    | Failed Fetch.Error


type alias User =
    { name : String, login : String }


type alias Settings =
    { theme : String }


type alias Repo =
    { name : String, stars : Int }


type Intent
    = ForUser
    | ForSettings
    | ForNotifications
    | ForRepos String


encodeIntent : Intent -> Encode.Value
encodeIntent intent =
    case intent of
        ForUser ->
            Encode.object [ ( "kind", Encode.string "user" ) ]

        ForSettings ->
            Encode.object [ ( "kind", Encode.string "settings" ) ]

        ForNotifications ->
            Encode.object [ ( "kind", Encode.string "notifications" ) ]

        ForRepos login ->
            Encode.object
                [ ( "kind", Encode.string "repos" )
                , ( "login", Encode.string login )
                ]


decodeIntent : Encode.Value -> Maybe Intent
decodeIntent value =
    let
        decoder =
            Decode.field "kind" Decode.string
                |> Decode.andThen
                    (\kind ->
                        case kind of
                            "user" ->
                                Decode.succeed ForUser

                            "settings" ->
                                Decode.succeed ForSettings

                            "notifications" ->
                                Decode.succeed ForNotifications

                            "repos" ->
                                Decode.map ForRepos (Decode.field "login" Decode.string)

                            _ ->
                                Decode.fail "unknown intent"
                    )
    in
    Decode.decodeValue decoder value |> Result.toMaybe
```

Assembling requests, and the common processing for starting them. Requests being joined are held in a dictionary from id to intent. This dictionary exists for cancellation and for discarding late responses. andStart skips starting an intent if the same intent is already being joined. This means that re-running LoadDashboard, or pressing RetryFailed repeatedly, never duplicates an in-flight request.

```elm
requestFor : Intent -> Fetch.Request
requestFor intent =
    let
        base =
            { method = "GET"
            , url = ""
            , headers = [ ( "Accept", "application/json" ) ]
            , body = Fetch.NoBody
            , responseType = Fetch.ExpectJson
            , timeoutMs = Just 5000
            , credentials = Fetch.SameOriginCredentials
            , cache = Fetch.DefaultCache
            , redirect = Fetch.FollowRedirect
            , tag = encodeIntent intent
            }
    in
    case intent of
        ForUser ->
            { base | url = "/api/user.json" }

        ForSettings ->
            { base | url = "/api/settings.json" }

        ForNotifications ->
            { base | url = "/api/notifications.json", timeoutMs = Just 3000 }

        ForRepos login ->
            { base | url = "/api/users/" ++ login ++ "/repos.json" }


startFetch : Intent -> Model -> ( Model, Cmd Msg )
startFetch intent model =
    let
        id =
            model.nextId
    in
    ( { model
        | nextId = id + 1
        , pending = Dict.insert id intent model.pending
      }
    , Fetch.request id (requestFor intent)
    )


andStart : Intent -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andStart intent ( model, cmd ) =
    if List.member intent (Dict.values model.pending) then
        ( model, cmd )

    else
        let
            ( nextModel, nextCmd ) =
                startFetch intent model
        in
        ( nextModel, Cmd.batch [ cmd, nextCmd ] )
```

The Model and update. Joining is expressed in a form where each completion updates its own slot and the whole converges. There is no operation that stops and waits.

```elm
type alias Model =
    { nextId : Int
    , pending : Dict Int Intent
    , user : LoadState User
    , settings : LoadState Settings
    , notifications : LoadState (List String)
    , repos : LoadState (List Repo)
    }


type Msg
    = LoadDashboard
    | RetryFailed
    | CancelAll
    | FetchDone Fetch.Outcome


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        LoadDashboard ->
            ( { model | user = Loading, settings = Loading, notifications = Loading }
            , Cmd.none
            )
                |> andStart ForUser
                |> andStart ForSettings
                |> andStart ForNotifications

        RetryFailed ->
            let
                intents =
                    List.filterMap identity
                        [ if isFailed model.user then
                            Just ForUser

                          else
                            Nothing
                        , if isFailed model.settings then
                            Just ForSettings

                          else
                            Nothing
                        , if isFailed model.notifications then
                            Just ForNotifications

                          else
                            Nothing
                        , case ( model.user, model.repos ) of
                            ( Loaded user, Failed _ ) ->
                                Just (ForRepos user.login)

                            _ ->
                                Nothing
                        ]

                retried =
                    { model
                        | user =
                            if List.member ForUser intents then
                                retryState model.user

                            else
                                model.user
                        , settings =
                            if List.member ForSettings intents then
                                retryState model.settings

                            else
                                model.settings
                        , notifications =
                            if List.member ForNotifications intents then
                                retryState model.notifications

                            else
                                model.notifications
                        , repos =
                            case model.user of
                                Loaded user ->
                                    if List.member (ForRepos user.login) intents then
                                        retryState model.repos

                                    else
                                        model.repos

                                _ ->
                                    model.repos
                    }
            in
            List.foldl andStart ( retried, Cmd.none ) intents

        CancelAll ->
            ( { model
                | pending = Dict.empty
                , user = stopLoading model.user
                , settings = stopLoading model.settings
                , notifications = stopLoading model.notifications
                , repos = stopLoading model.repos
              }
            , Cmd.batch (List.map Fetch.cancel (Dict.keys model.pending))
            )

        FetchDone outcome ->
            case Dict.get outcome.id model.pending of
                Nothing ->
                    ( model, Cmd.none )

                Just intent ->
                    applyIntent intent outcome.result
                        { model | pending = Dict.remove outcome.id model.pending }
```

Dispatching completions. At the point where fetching the user completes, the fetch of the dependent repositories is fired from here. A response from a cancelled request is discarded at the entrance of FetchDone, because its id no longer remains in the dictionary.

```elm
applyIntent : Intent -> Result Fetch.Error Fetch.Response -> Model -> ( Model, Cmd Msg )
applyIntent intent result model =
    case ( intent, result ) of
        ( ForUser, Ok response ) ->
            case Decode.decodeString userDecoder response.body of
                Ok user ->
                    startFetch (ForRepos user.login)
                        { model | user = Loaded user, repos = Loading }

                Err _ ->
                    ( { model | user = Failed (Fetch.BadEnvelope "user body") }, Cmd.none )

        ( ForUser, Err error ) ->
            ( { model | user = Failed error }, Cmd.none )

        ( ForSettings, Ok response ) ->
            ( { model | settings = decodeOrFail settingsDecoder response.body }, Cmd.none )

        ( ForSettings, Err error ) ->
            ( { model | settings = Failed error }, Cmd.none )

        ( ForNotifications, Ok response ) ->
            ( { model | notifications = decodeOrFail (Decode.list Decode.string) response.body }, Cmd.none )

        ( ForNotifications, Err error ) ->
            ( { model | notifications = Failed error }, Cmd.none )

        ( ForRepos _, Ok response ) ->
            ( { model | repos = decodeOrFail (Decode.list repoDecoder) response.body }, Cmd.none )

        ( ForRepos _, Err error ) ->
            ( { model | repos = Failed error }, Cmd.none )


decodeOrFail : Decode.Decoder a -> String -> LoadState a
decodeOrFail decoder body =
    case Decode.decodeString decoder body of
        Ok value ->
            Loaded value

        Err _ ->
            Failed (Fetch.BadEnvelope "body")


userDecoder : Decode.Decoder User
userDecoder =
    Decode.map2 User
        (Decode.field "name" Decode.string)
        (Decode.field "login" Decode.string)


settingsDecoder : Decode.Decoder Settings
settingsDecoder =
    Decode.map Settings
        (Decode.field "theme" Decode.string)


repoDecoder : Decode.Decoder Repo
repoDecoder =
    Decode.map2 Repo
        (Decode.field "name" Decode.string)
        (Decode.field "stars" Decode.int)


isLoaded : LoadState a -> Bool
isLoaded state =
    case state of
        Loaded _ ->
            True

        _ ->
            False


isFailed : LoadState a -> Bool
isFailed state =
    case state of
        Failed _ ->
            True

        _ ->
            False


stopLoading : LoadState a -> LoadState a
stopLoading state =
    case state of
        Loading ->
            NotAsked

        other ->
            other


retryState : LoadState a -> LoadState a
retryState state =
    case state of
        Failed _ ->
            Loading

        other ->
            other


dashboardReady : Model -> Bool
dashboardReady model =
    isLoaded model.user
        && isLoaded model.settings
        && isLoaded model.notifications
```

When you want to fire a single piece of processing after waiting for everything to complete, then after applying applyIntent, check each time that pending is empty and that every required slot is Loaded. The checkpoint of the join is placed at this single point of checking.

### 9.6 elm/Fetch/Builder.elm

```elm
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
```

## 10. Distribution

Because a module containing ports cannot be published as a package, distribution takes the copy-into-your-source form. The user brings Ports.elm, Fetch.elm, and fetch-runtime.js into their own source tree; the builder module under elm/Fetch/Builder.elm is an optional fourth file and thereafter maintains them as their own code. This approach is isomorphic to the distribution model of shadcn/ui, and it also turns the constraint into an experiential advantage. Because the full text of the runtime code is in the user's hands, it can be audited, and default policy values can be changed to suit the user's own needs.

The cost is that upstream fixes do not propagate automatically. In particular, fixes concerning validation on the receiving side may follow a path where they remain old in the user's hands. As a countermeasure, room is left to include the protocol version in the envelope, and an operating rule is set down: the version is stated at the top of copied files.

## 11. Test Strategy

Verification is divided into three layers.

First, unit tests of encoding and decoding on the Elm side. Using elm-test, they pin down that the output of encodeRequest, which Fetch.elm exposes for testing, matches the shape of the protocol, and that an incoming envelope falls correctly into an Outcome through decodeOutcome.

Second, unit tests of the JavaScript runtime. In a Node environment with fetch replaced, they verify the shape of the response envelope for a given envelope, the classification of cancellation and timeouts, and that the copy of the tag matches.

Third, contract tests through both sides. They pass an encoded request to the runtime and confirm, over a representative set of requests, that the returned envelope can be decoded on the Elm side. A change to the protocol is not made without an accompanying update to these tests.

## 12. Limitations

- Upload progress cannot be obtained. This is a limitation of fetch itself
- Transferring large binaries is not suitable, because of the size increase of base64 and the conversion cost at the port
- Response streaming is not supported. If it were extended, a form that adds fragment envelopes carrying an id as a kind of outcome and receives them on the subscription side would be consistent with the protocol
- Multipart FormData with file parts is not supported. Field-only forms are covered by UrlEncodedBody; file parts have no representation that can cross a port yet
- Cancellation does not stop processing on the server side; it stops receiving the response

## 13. Future Work

- Adding streaming responses to the protocol, and their representation on the subscription side
- Deciding whether a convenience layer that holds functions is needed. This is decided after seeing the operational track record of the tag approach
- Packaging the pure part. Separate out the parts of Fetch.elm that do not depend on Ports, and publish them as an ordinary package
- Operation of protocol version numbers from 2 onward. Adding a field keeps the compatibility of interpreting a missing field with its default, and the version number is raised at the point of a breaking change

## 14. Summary

There are three main points to this design. Continuations are expressed as data called tags, keeping the Elm-side state at zero. The communication protocol is made explicit as a stable boundary, making the implementations on both sides independently verifiable. Distribution follows the constraint and is by copying, turning the auditability of the runtime code into the user's benefit. The difficulty of handling fetch's Promises is absorbed by fixing the protocol for correlation, failure, and cancellation correctly exactly once, and that protocol is this library's substantive deliverable.
