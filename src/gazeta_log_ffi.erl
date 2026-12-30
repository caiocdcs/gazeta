-module(gazeta_log_ffi).
-export([configure/0, describe/1, format/2]).

%% Replaces only how lines look; levels and filters stay as they are.
configure() ->
    logger:update_handler_config(default, #{
        formatter => {?MODULE, #{colored => is_colored()}}
    }),
    nil.

is_colored() ->
    Asked = [os:getenv(Name) || Name <- ["NO_COLOR", "NO_COLOUR"]],
    IsPlain = lists:any(fun(V) -> V =/= false andalso V =/= "" end, Asked),
    not IsPlain andalso is_terminal().

is_terminal() ->
    try proplists:get_value(stdout, io:getopts(user), false) =:= true
    catch _:_ -> false
    end.

%% One line per event. Crash reports hold the arguments and the state of what
%% crashed, such as a request with its password, so only the kind of crash and
%% the names of functions are taken from them.
format(#{level := Level, msg := Msg}, Config) ->
    Line = try message(Msg) catch _:_ -> <<"something crashed">> end,
    [level(Level, maps:get(colored, Config, false)), $\s, one_line(Line), $\n].

message({string, Text}) -> unicode:characters_to_binary(Text);
message({report, Report}) when is_map(Report) -> report(Report);
message({report, Report}) when is_list(Report) -> report(maps:from_list(Report));
message({Format, []}) -> unicode:characters_to_binary(io_lib:format(Format, []));
message({_, Args}) -> join([<<"a process crashed: ">>, describe(lists:last(Args))]).

%% `gen_statem` and the like name the reason differently, or not at all.
report(#{label := {proc_lib, crash}, report := [Info | _]}) ->
    {_Class, Reason, Stack} = proplists:get_value(error_info, Info),
    Name = case proplists:get_value(registered_name, Info) of
        Found when is_atom(Found), Found =/= [], Found =/= undefined -> [$\s, atom_to_binary(Found)];
        _ -> []
    end,
    join([<<"process">>, Name, <<" crashed: ">>, describe({Reason, Stack})]);
report(#{label := {supervisor, What}, report := Report}) ->
    join([<<"supervisor, ">>, describe(What), <<": ">>, describe(proplists:get_value(reason, Report))]);
report(#{label := Label, reason := Reason}) ->
    join([label(Label), <<": ">>, describe(Reason)]);
report(#{label := Label}) -> label(Label);
report(_) -> <<"something crashed">>.

label({A, B}) when is_atom(A), is_atom(B) -> join([atom_to_binary(A), $\s, atom_to_binary(B)]);
label(A) when is_atom(A) -> atom_to_binary(A);
label(_) -> <<"something crashed">>.

%% What went wrong, by names alone. Anything else could be data.
describe(#{gleam_error := Kind, message := Text, module := Module, function := Function, line := Line}) ->
    join([atom_to_binary(Kind), <<" in ">>, Module, $., Function, $:, integer_to_binary(Line), <<": ">>, Text]);
describe({Reason, [{M, F, _, Where} | _] = Stack}) when is_atom(M), is_atom(F), is_list(Where) ->
    Calls = [call(Frame) || Frame <- lists:sublist(Stack, 5)],
    join([describe(Reason), <<", at ">>, lists:join(<<" < ">>, Calls)]);
describe({Reason, {M, F, _}}) when is_atom(M), is_atom(F) ->
    join([describe(Reason), <<" in ">>, atom_to_binary(M), $:, atom_to_binary(F)]);
describe(Reason) when is_atom(Reason) -> atom_to_binary(Reason);
describe(Reason) when is_tuple(Reason), tuple_size(Reason) > 0 -> describe(element(1, Reason));
describe(_) -> <<"an error">>.

call({M, F, Args, Where}) ->
    Arity = case Args of
        _ when is_list(Args) -> length(Args);
        _ -> Args
    end,
    Line = case proplists:get_value(line, Where) of
        undefined -> [];
        Number -> [$:, integer_to_binary(Number)]
    end,
    [atom_to_binary(M), $:, atom_to_binary(F), $/, integer_to_binary(Arity), Line].

join(Parts) -> unicode:characters_to_binary(Parts).

%% Servers put anything in their errors, also what looks like another line.
one_line(Text) -> re:replace(Text, "[\\x00-\\x1f\\x7f]+", " ", [global, {return, binary}]).

level(Level, Colored) ->
    {Color, Name} = case Level of
        error -> {"31", "ERROR"};
        warning -> {"33", "WARN"};
        notice -> {"32", "NOTICE"};
        info -> {"34", "INFO"};
        debug -> {"36", "DEBUG"};
        _ -> {"41", "CRITICAL"}
    end,
    case Colored of
        true -> ["\x1b[1;", Color, "m", Name, "\x1b[0m"];
        false -> Name
    end.
