-module(gazeta_log_test_ffi).
-export([capture/1, crash_with/1, log/2]).

%% What is logged, as it would be printed, while Work runs.
capture(Work) ->
    #{level := Before} = logger:get_primary_config(),
    #{level := Printed} = maps:merge(#{level => all}, element(2, logger:get_handler_config(default))),
    Id = list_to_atom("capture" ++ integer_to_list(erlang:unique_integer([positive]))),
    ok = logger:add_handler(Id, ?MODULE, #{config => self(), formatter => {gazeta_log_ffi, #{}}}),
    logger:set_handler_config(default, level, none),
    logger:set_primary_config(level, debug),
    try
        Work(),
        %% Processes that crash log on their own.
        timer:sleep(100)
    after
        logger:remove_handler(Id),
        logger:set_primary_config(level, Before),
        logger:set_handler_config(default, level, Printed)
    end,
    collect([]).

log(Event, #{config := Pid, formatter := {Module, Config}}) ->
    Pid ! {logged, unicode:characters_to_binary(Module:format(Event, Config))}.

collect(Lines) ->
    receive {logged, Line} -> collect([Line | Lines])
    after 0 -> iolist_to_binary(lists:reverse(Lines))
    end.

%% Every way to crash with data at hand.
crash_with(Secret) ->
    Call = fun() -> gen_server:call(nobody, {request, Secret}) end,
    proc_lib:spawn(Call),
    spawn(Call),
    spawn(fun() -> erlang:error({badmatch, Secret}) end),
    spawn(fun() -> erlang:error(function_clause, [Secret]) end),
    proc_lib:spawn(fun() -> exit({shutdown_with, Secret}) end),
    spawn(fun() -> binary_to_integer(Secret) end),
    logger:error(#{label => {gen_server, terminate}, last_message => Secret, state => Secret, reason => {badarg, [{a, b, [Secret], []}]}}),
    logger:error(#{unknown => Secret}),
    logger:error("~p", [Secret]),
    nil.
