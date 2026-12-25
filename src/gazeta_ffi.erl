-module(gazeta_ffi).
-export([once/2, pbkdf2/3]).

%% Runs Make the first time Key is asked for and keeps the result for as
%% long as the program runs.
once(Key, Make) ->
    case persistent_term:get({gazeta, Key}, undefined) of
        undefined ->
            Value = Make(),
            persistent_term:put({gazeta, Key}, Value),
            Value;
        Value ->
            Value
    end.

pbkdf2(Password, Salt, Iterations) ->
    crypto:pbkdf2_hmac(sha256, Password, Salt, Iterations, 32).
