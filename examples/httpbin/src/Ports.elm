port module Ports exposing (fetchIn, fetchOut)

import Json.Encode as Encode


port fetchOut : Encode.Value -> Cmd msg


port fetchIn : (Encode.Value -> msg) -> Sub msg
