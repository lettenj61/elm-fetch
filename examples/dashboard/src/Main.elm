module Main exposing (main)

import Browser
import Dict exposing (Dict)
import Fetch
import Html exposing (Html, div, text)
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


init : () -> ( Model, Cmd Msg )
init _ =
    ( { nextId = 1
      , pending = Dict.empty
      , user = NotAsked
      , settings = NotAsked
      , notifications = NotAsked
      , repos = NotAsked
      }
    , Cmd.none
    )


view : Model -> Html Msg
view model =
    div [] [ text (if dashboardReady model then "ready" else "loading") ]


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
