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
