# Elm から fetch を完全に使うための port ライブラリ設計書

版: 0.2（設計段階。コード例の実行検証で見つかった問題を反映済み。Elm 側のコード例は elm 0.19.1 でコンパイル確認済み）
対象: Elm 0.19、ブラウザの WHATWG Fetch API

## 1. 概要

本書は、Elm アプリケーションからブラウザの fetch を、その制御の細部まで含めて利用するための再利用可能な副作用コードの設計を述べるものである。成果物は通常の Elm パッケージではなく、アプリケーションのソースへ組み込む前提のモジュール群と、小さい JavaScript ランタイムの組である。

Elm 標準の elm/http は XMLHttpRequest を土台としており、次に挙げる点で fetch と差がある。要求の中断は AbortController 経由では制御できない。要求と応答の細部、たとえば credentials や cache の方針や redirect の扱いを個別に指定できない。応答本文のストリーミング読み取りはできない。本文の種類も、文字列と JSON とバイト列を中心とした限られた範囲に固定されている。これらが必要なアプリケーションは、現状では port を自前で設計し、JavaScript 側の配線を毎回書き直すことになる。本ライブラリは、その配線を一度だけ正しく設計し、再利用可能な形に固定することを目的とする。なお本版の範囲は、メソッドとヘッダと本文とタイムアウトと中断と応答本文の種類の制御に、credentials と cache と redirect の個別指定を加えたところまでであり、FormData と応答のストリーミングは、13節に挙げる今後の拡張である。題名の「完全に」は、この拡張まで含めた最終形の目標を指す。

## 2. 前提となる制約

設計は次の制約を出発点とする。

第一に、port を含むモジュールは Elm のパッケージとして公開できない。port 宣言はアプリケーションの側に置く必要があり、ライブラリは純粋な部分と、アプリケーション側へ写し取る薄い層とに分割せざるを得ない。

第二に、port を通る値は JSON に近い形の値だけであり、関数や DOM オブジェクトや AbortController のような参照は通れない。JavaScript 側のオブジェクトは、識別子を介して間接的に扱う必要がある。

第三に、Elm の Cmd には継続がない。要求を送出した時点で、応答をどの処理へ届けるかは、値の側に表現しなければならない。

第四に、fetch の Promise は一方向の非同期処理であり、Elm の世界へ橋渡しするには、相関の取り方と、失敗の表現と、中断の伝播を規約として定める必要がある。

## 3. 設計目標と非目標

目標は次のとおりである。

- fetch の主要な機能を Elm の型付き API から利用できること。本文の種類は文字列、JSON、バイト列を対象とし、要求ごとに中断とタイムアウトを指定できること。FormData は今後の拡張とする
- Elm 側に暗黙の状態を持たないこと。ライブラリの利用が、アプリケーションの Model の形を制約しないこと
- 関数を Model に保持する設計を強制しないこと。継続はデータとして表現すること
- JavaScript 側のランタイムが小さく、全量を読んで監査できること
- 通信規約が明示され、Elm 側と JavaScript 側を独立にテストできること

非目標は次のとおりである。

- 送信側の進捗取得。fetch には送信の進捗を取る手段が存在しないため、対象外とする
- 応答本文のストリーミング読み取り。第2段階の課題とし、本書では規約の拡張点だけを示す
- elm/http の意味論との互換。特に、HTTP のエラー状態を失敗として扱う意味論は採用しない。理由は7節で述べる

## 4. 全体構成

構成要素は4つである。

- Ports.elm は、アプリケーション側に置かれる port モジュールである。送出用の fetchOut と受信用の fetchIn の一対だけを持つ
- Fetch.elm は、型定義と、封筒の符号化と復号と、要求と中断と購読の公開関数を持つモジュールである。アプリケーションのソースへ写し取って使う。純粋な計算のみからなるため、将来的にパッケージ化できる部分はこの内部に寄せてある
- fetch-runtime.js は、JavaScript 側のランタイムである。封筒の解釈、fetch の実行、中断の管理、結果の返送を行う
- アプリケーション本体は、要求の意図を表すデータ型を自ら定義し、完了の振り分けを通常の update の場合分けとして書く

処理の流れは次のとおりである。アプリケーションが Fetch.request を呼ぶと、要求は封筒として符号化され、fetchOut を通ってランタイムへ届く。ランタイムは fetch を実行し、結果を応答の封筒として fetchIn へ送る。Fetch.subscriptions が封筒を復号して Outcome を作り、アプリケーションのメッセージとして届ける。アプリケーションは Outcome に含まれるタグから意図を復元し、処理を振り分ける。

この構成は、アプリが一対の port の上に複数の作用モジュールを相乗りさせる elm-port-funnel の設計と同型であり、本ライブラリはその fetch 専用の具体化と位置付けられる。

## 5. 通信規約

Elm 側と JavaScript 側の間では、JSON 値の封筒だけが行き来する。規約は本ライブラリの安定した境界であり、両側の実装はこの規約に対して独立に置き換え可能である。

### 5.1 送出封筒

送出封筒は kind フィールドで区別される。

要求の封筒は次のフィールドを持つ。

- kind: 文字列 "request"
- v: 規約の版番号。整数で、本版は 1 である。欠けた封筒は版番号導入前のものとして扱い、項目の欠落は既定値で解釈する。ランタイムが知らない版番号の封筒は、分類 invalid の失敗として返す
- id: 要求の識別子。整数。発行はアプリケーション側の責務であり、ライブラリは重複を検査しない
- tag: 任意の JSON 値。ランタイムは内容を解釈せず、応答封筒へそのまま写して返す
- method: HTTP メソッドの文字列
- url: 要求先の文字列
- headers: キーと値の組の配列
- body: 本文の判別オブジェクト。kind が "none"、"text"、"json"、"bytes" のいずれかで、本文の実体を対応するフィールドに持つ。バイト列は base64 文字列で運ぶ
- responseType: "text"、"json"、"bytes" のいずれか。応答本文の読み取り方を指定する
- timeoutMs: タイムアウトのミリ秒。null の場合は無制限
- credentials: "omit"、"same-origin"、"include" のいずれか。欠けた場合はブラウザの既定である "same-origin" として解釈する
- cache: "default"、"no-store"、"reload"、"no-cache"、"force-cache"、"only-if-cached" のいずれか。欠けた場合はブラウザの既定として解釈する
- redirect: "follow"、"error"、"manual" のいずれか。欠けた場合はブラウザの既定である "follow" として解釈する

中断の封筒は、kind が "cancel" で、対象の id を持つ。

### 5.2 受信封筒

受信封筒は次のフィールドを持つ。

- id: 対応する要求の識別子
- tag: 要求時に渡されたタグの写し
- outcome: "response" または "failure"

outcome が "response" の場合、status、statusText、headers、body を持つ。body は、responseType が "bytes" の場合は base64 文字列、それ以外の場合は文字列である。outcome が "failure" の場合、errorKind と message を持つ。errorKind は "network"、"timeout"、"abort"、"invalid" のいずれかである。invalid は、id の重複や、不正な base64 や、本文を持つことができないメソッドへの本文の指定など、要求そのものの誤りを表し、通信の失敗とは区別される。

### 5.3 タグの意味論

タグは本設計の中心である。タグは、要求の発信元が完了時に必要とする文脈を、JSON 値として運ぶための欄である。ランタイムはタグを不透明な値として扱い、解釈も変換も行わない。このため、継続は関数ではなくデータとして表現される。アプリケーションは、意図を表す自前の型をタグへ符号化して渡し、完了時に復号して振り分ける。意図に実行時のデータが要る場合、たとえば取得済みの資源の識別子を引き継ぐ場合は、その値をタグの内部に含める。

この方式により、Elm 側は保留中の要求の表を持つ必要がない。相関は、タグの写しと id の組で完結する。例外は中断であり、中断には対象の id が要るため、中断を使いたいアプリケーションは、発信中の id を自らの Model に保持する。

## 6. Elm 側 API

公開する型と関数は次のとおりである。全文は9節のコード例に収めた。

- ResponseType は、応答本文の読み取り方を表す。ExpectText、ExpectJson、ExpectBytes の3つである。ExpectJson は読み取り自体は文字列として行い、JSON としての解釈はアプリケーション側の責務とする。これは、復号の失敗を Fetch 側の失敗と混同しないためである
- Body は、要求本文の種類を表す。NoBody、TextBody、JsonBody、Base64Body の4つである
- Request は、要求の仕様のレコードである。method、url、headers、body、responseType、timeoutMs、credentials、cache、redirect、tag を持つ
- Credentials は、資格情報の送り方を表す。OmitCredentials、SameOriginCredentials、IncludeCredentials の3つである
- CacheMode は、キャッシュの扱いを表す。DefaultCache、NoStoreCache、ReloadCache、NoCache、ForceCache、OnlyIfCachedCache の6つである
- RedirectMode は、リダイレクトの扱いを表す。FollowRedirect、ErrorOnRedirect、ManualRedirect の3つである
- Response は、応答のレコードである。status、statusText、headers、body を持つ
- Error は、失敗の分類である。NetworkError、Timeout、Aborted、InvalidInput、BadEnvelope の5つである。InvalidInput は id の重複を含む要求側の誤りを表す。BadEnvelope は、受信封筒自体が規約に従わない場合に予約される
- Outcome は、完了の通知である。id、tag、result を持ち、result は Error か Response の Result である
- request は、id と Request を受けて Cmd を返す
- cancel は、id を受けて中断の Cmd を返す
- subscriptions は、Outcome をアプリケーションのメッセージへ変換する関数を受けて Sub を返す
- encodeRequest と decodeOutcome は、主要な API ではないが、11節のテストのために公開する。利用側のコードから直接呼ぶことは想定しない

## 7. 設計判断とその根拠

### 7.1 継続を関数ではなくタグで表す

代替案は、保留表に完了時のメッセージ生成関数を保持する方式である。この方式は呼び出しの書き味が直接的になる一方、関数を Model に保持することになり、Elm のデバッガの時間移動と相性が悪く、部品の状態をアプリケーションの Model へ埋め込む必要も生じる。タグ方式は、呼び出しごとに意図の型へ1ケースを足す冗長さと引き換えに、Elm 側の状態をゼロにでき、振り分けを通常の update の場合分けへ寄せられる。本ライブラリはタグ方式を土台とし、関数方式は利便層として上に載せる余地を残す。

### 7.2 HTTP のエラー状態を失敗としない

fetch の意味論では、404 や 500 は応答であり、Promise の拒否はネットワークの失敗と中断の場合に限られる。本ライブラリはこの意味論をそのまま採用する。状態コードの解釈はアプリケーションの責務であり、ライブラリが失敗へ畳むと、応答本文を伴うエラー処理が書けなくなる。

### 7.3 バイト列を base64 で運ぶ

port を通る値にはバイト列の直接の表現がない。数値の配列で運ぶ方法は、容量と変換費用の両面で不利であり、base64 文字列を採用する。容量は約3割増える。この制約は、大きなバイナリの転送には本ライブラリが向かないことを意味し、制限事項として明示する。

### 7.4 ID の発行をアプリケーションの責務とする

ライブラリが ID を発行するには、乱数か、数え上げの状態のいずれかが要る。乱数は Cmd の非同期性を完了処理へ持ち込み、状態は7.1で避けた部品化を招く。単調に増える整数の保持はアプリケーションにとって小さい負担であり、発行を責務として明示する方が、全体の単純さを保てる。中断を使わないアプリケーションは、ID を意識する必要はない。

## 8. JavaScript 側ランタイムの仕様

ランタイムの責務は次のとおりである。

- fetchOut を購読し、封筒の kind に応じて要求の実行と中断を処理する
- 実行中の要求について、id と AbortController の対応を表で保持する。完了した要求の項目は、その都度削除する。削除は、表に残っている項目が自分が登録したものと同一の場合に限る
- 既に実行中の id と同じ id の要求が届いた場合は、実行せず、失敗の分類を invalid として即座に返す。id の重複時に中断が静かに効かなくなる事態を避けるためである
- timeoutMs が指定された場合、制限時間の経過で中断し、失敗の分類を timeout とする。通常の中断は abort、fetch の実行時の例外は network とする
- 要求の組み立て段階の誤りは、分類を invalid として返す。不正な base64 の復号の失敗や、本文を持つことができないメソッドへの本文の指定が該当する
- 要求本文を kind に応じて組み立てる。bytes の場合は base64 をバイト列へ戻す。json の場合、Content-Type が指定されていなければ "application/json" を補う
- 応答本文を responseType に応じて読み取る。bytes の場合はバイト列を base64 へ変換する
- 結果を受信封筒として fetchIn へ送る。タグは要求封筒の値をそのまま写す
- credentials、cache、redirect は、封筒に値がある場合だけ検証して fetch の引数へ渡す。許容値以外の文字列は、組み立て段階の誤りとして分類 invalid で返す。値が欠けた封筒は版番号導入前のものとして扱い、ブラウザの既定に委ねる
- 封筒の v があり、ランタイムが知る版番号と異なる場合は、実行せず分類 invalid の失敗として返す

ランタイムは単一のファイルで、規模は200行から300行を目安とする。依存を持たず、全文の監査が可能な状態を保つ。

## 9. コード例

### 9.1 port モジュール

アプリケーション側に置く Ports.elm である。

```elm
port module Ports exposing (fetchIn, fetchOut)

import Json.Encode as Encode


port fetchOut : Encode.Value -> Cmd msg


port fetchIn : (Encode.Value -> msg) -> Sub msg
```

### 9.2 Fetch.elm

写し取って使う Fetch.elm の全文である。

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
    Decode.map4 Response
        (Decode.field "status" Decode.int)
        (Decode.field "statusText" Decode.string)
        (Decode.field "headers" (Decode.list (Decode.map2 Tuple.pair (Decode.index 0 Decode.string) (Decode.index 1 Decode.string))))
        (Decode.field "body" Decode.string)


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

### 9.3 JavaScript ランタイム

fetch-runtime.js の全文である。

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

入口の HTML での配線は次のとおりである。

```html
<div id="app"></div>
<script src="elm.js"></script>
<script type="module">
  import { attachFetch } from "./fetch-runtime.js";
  const app = Elm.Main.init({ node: document.getElementById("app") });
  attachFetch(app);
</script>
```

### 9.4 単純な利用例

利用者プロフィールを JSON で取得し、中断もできるアプリケーションである。タグは文字列で足りる。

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

### 9.5 複雑な利用例: 複数の要求の待ち合わせ

ダッシュボードの表示時に、利用者と設定と通知を並行して取得し、利用者の取得を起点にリポジトリの取得を連鎖させ、失敗した要求だけを再試行し、全体を一括で中断できる例である。Fetch.elm とランタイムは9.4と同じものをそのまま使う。ここでは意図を型として定義し、タグへ構造を持たせる。

意図の定義と符号化である。ForRepos は、完了時に要るログイン名をタグの内部に保持する。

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

要求の組み立てと、開始の共通処理である。待ち合わせ中の要求は、id から意図への辞書で保持する。この辞書は中断と、遅延応答の破棄のためにある。andStart は、同じ意図が待ち合わせ中にあれば開始を省く。これにより、LoadDashboard の再実行や RetryFailed の連打で、進行中の要求が重複することはない。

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

Model と update である。待ち合わせは、各完了が自分の枠を更新し、全体が収束する形で表現する。止まって待つ操作は存在しない。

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

完了の振り分けである。利用者の取得が完了した時点で、依存するリポジトリの取得がここから発射される。中断済みの要求の応答は、辞書に id が残っていないため、FetchDone の入口で破棄される。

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

全体の完了を待って単一の処理を発火させたい場合は、applyIntent の適用後に、pending が空であり、かつ必要な枠がすべて Loaded であるかを毎回確認する。待ち合わせの関所は、この確認の一点に置く。

## 10. 配布形態

port を含むモジュールはパッケージとして公開できないため、配布は写し取りの形を取る。利用者は、Ports.elm と Fetch.elm と fetch-runtime.js を自分のソースへ取り込み、以後は自分のコードとして保守する。この方式は shadcn/ui の配布形態と同型であり、制約を体験上の利点へ変えるものでもある。実行時コードの全文が利用者の手元にあるため、監査が可能であり、方針の既定値を自分の都合に合わせて変更できる。

代償として、上流の修正は自動では伝播しない。特に受信側の検証に関わる修正は、利用者の手元で古いまま残る経路がありうる。対策として、通信規約の版を封筒へ含める余地を残し、写し取ったファイルの冒頭に版を明記する運用を定める。

## 11. テスト戦略

検証は3層に分ける。

第一に、Elm 側の符号化と復号の単体テストである。Fetch.elm がテスト用に公開する encodeRequest の出力が規約の形と一致すること、受信封筒が decodeOutcome で Outcome へ正しく落ちることを、elm-test で固定する。

第二に、JavaScript 側ランタイムの単体テストである。fetch を差し替えた Node の環境で、封筒に対する応答封筒の形、中断とタイムアウトの分類、タグの写しの一致を検証する。

第三に、両側を通した契約テストである。符号化した要求をランタイムへ渡し、返った封筒が Elm 側で復号できることを、代表的な要求の集合について確認する。規約の変更は、このテストの更新を伴わなければ行わない。

## 12. 制限事項

- 送信の進捗は取得できない。これは fetch 自体の制限である
- 大きなバイナリの転送は、base64 の容量増と port の変換費用のため適さない
- 応答のストリーミングは未対応である。拡張する場合は、id を持つ断片の封筒を outcome の一種として追加し、購読側で受け取る形が規約と整合する
- FormData の組み立ては、項目の列を Body の一種として追加する拡張で対応できるが、本書の範囲では JsonBody と TextBody で代替する
- 中断は、サーバ側の処理を止めるものではなく、応答の受け取りをやめるものである

## 13. 今後の課題

- 応答ストリーミングの規約追加と、購読側の表現
- 関数を保持する利便層の要否の判断。タグ方式の運用実績を見てから決める
- 純粋な部分のパッケージ化。Fetch.elm のうち Ports へ依存しない部分を切り分け、通常のパッケージとして公開する
- 通信規約の版番号 2 以後の運用。項目の追加は欠落を既定値で解釈する互換を保ち、破壊的な変更の時点で版番号を上げる

## 14. まとめ

本設計の要点は3つである。継続をタグというデータで表し、Elm 側の状態をゼロに保つこと。通信規約を安定した境界として明示し、両側の実装を独立に検証可能にすること。配布は制約に従って写し取りとし、実行時コードの監査可能性を利用者の利益へ変えること。fetch の Promise の扱いの難しさは、相関と失敗と中断の規約を一度だけ正しく定めることで吸収され、その規約が本ライブラリの実質的な成果物である。
