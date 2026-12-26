-module(gazeta_ffi).
-export([download/5, escape_ampersands/1, once/2, parse_xml/1, pbkdf2/3, resolve/1, run_program/4]).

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

%% The HTML parser drops every & that starts no entity: "Q&A" and the
%% addresses of many links have one.
escape_ampersands(Html) ->
    Bare = "&(?!([a-zA-Z][a-zA-Z0-9]*|#[0-9]+|#[xX][0-9a-fA-F]+);)",
    re:replace(Html, Bare, "\\&amp;", [global, {return, binary}]).

%% XML as nested {element, Name, Attributes, Children} and {text, Text}.
%% Entities of its own are refused: a few lines of them can fill the memory
%% or read files.
parse_xml(Xml) ->
    Options = [
        {event_fun, fun xml_event/3},
        {event_state, [{root, [], []}]},
        disallow_entities,
        skip_external_dtd
    ],
    try xmerl_sax_parser:stream(Xml, Options) of
        {ok, [{root, [], Found}], _} ->
            case [E || E = {element, _, _, _} <- Found] of
                [Root | _] -> {ok, Root};
                [] -> {error, nil}
            end;
        _ -> {error, nil}
    catch
        _:_ -> {error, nil}
    end.

xml_event({startElement, _, _, Name, Attributes}, _, Open) ->
    Pairs = [{xml_name({P, N}), xml_text(V)} || {_, P, N, V} <- Attributes],
    [{xml_name(Name), Pairs, []} | Open];
xml_event({endElement, _, _, _}, _, [{Name, Attributes, Inside} | Open]) ->
    xml_add({element, Name, Attributes, lists:reverse(Inside)}, Open);
xml_event({characters, Text}, _, Open) ->
    xml_add({text, xml_text(Text)}, Open);
xml_event(_, _, Open) ->
    Open.

xml_add(Node, [{Name, Attributes, Inside} | Open]) ->
    [{Name, Attributes, [Node | Inside]} | Open].

xml_name({[], Name}) -> xml_text(Name);
xml_name({Prefix, Name}) -> xml_text([Prefix, $:, Name]).

xml_text(Text) -> unicode:characters_to_binary(Text).

%% The IPv4 addresses of a host.
resolve(Host) ->
    case inet:getaddrs(binary_to_list(Host), inet) of
        {ok, Addresses} -> {ok, Addresses};
        {error, _} -> {error, nil}
    end.

%% GET without following redirects, giving up past MaxBytes. Url names the
%% address to connect to; Name is the host asked for, which the certificate
%% has to match.
download(Url, Name, Headers, TimeoutMs, MaxBytes) ->
    Host = binary_to_list(Name),
    Ssl = [
        {verify, verify_peer},
        {cacerts, public_key:cacerts_get()},
        {server_name_indication, Host},
        {customize_hostname_check,
            [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]}
    ],
    HttpOptions = [
        {ssl, Ssl},
        {autoredirect, false},
        {timeout, TimeoutMs},
        {connect_timeout, 10000}
    ],
    Request = {
        binary_to_list(Url),
        [{binary_to_list(K), binary_to_list(V)} || {K, V} <- Headers]
    },
    Options = [{sync, false}, {stream, self}, {body_format, binary}],
    case httpc:request(get, Request, HttpOptions, Options) of
        {ok, Ref} ->
            Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
            receive_body(Ref, [], [], MaxBytes, Deadline);
        {error, _} ->
            {error, <<"can't connect">>}
    end.

receive_body(Ref, Headers, Parts, Left, Deadline) ->
    Wait = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {http, {Ref, stream_start, NewHeaders}} ->
            receive_body(Ref, NewHeaders, Parts, Left, Deadline);
        {http, {Ref, stream, Part}} when byte_size(Part) > Left ->
            httpc:cancel_request(Ref),
            {error, <<"the page is too large">>};
        {http, {Ref, stream, Part}} ->
            receive_body(Ref, Headers, [Part | Parts], Left - byte_size(Part), Deadline);
        {http, {Ref, stream_end, _}} ->
            {ok, {200, to_binaries(Headers), iolist_to_binary(lists:reverse(Parts))}};
        {http, {Ref, {{_, Status, _}, AnswerHeaders, _}}} ->
            {ok, {Status, to_binaries(AnswerHeaders), <<>>}};
        {http, {Ref, {error, _}}} ->
            {error, <<"can't connect">>}
    after Wait ->
        httpc:cancel_request(Ref),
        {error, <<"no answer in time">>}
    end.

to_binaries(Headers) ->
    [{string:lowercase(list_to_binary(K)), list_to_binary(V)} || {K, V} <- Headers].

%% Runs a program with File as its input and gives what it prints. A port
%% can't close a program's input, so a shell opens the file for it; the
%% names are arguments, never part of the command.
run_program(Program, Args, File, TimeoutMs) ->
    case os:find_executable(binary_to_list(Program)) of
        false ->
            {error, <<Program/binary, " is not installed">>};
        Path ->
            Script = "input=$1; shift; exec \"$@\" < \"$input\" 2>/dev/null",
            Port = open_port({spawn_executable, "/bin/sh"}, [
                {args, ["-c", Script, "sh", File, Path | Args]},
                exit_status,
                binary,
                use_stdio
            ]),
            Deadline = erlang:monotonic_time(millisecond) + TimeoutMs,
            collect(Port, [], Deadline)
    end.

collect(Port, Output, Deadline) ->
    Wait = max(0, Deadline - erlang:monotonic_time(millisecond)),
    receive
        {Port, {data, Data}} ->
            collect(Port, [Data | Output], Deadline);
        {Port, {exit_status, 0}} ->
            {ok, iolist_to_binary(lists:reverse(Output))};
        {Port, {exit_status, _}} ->
            {error, <<"it failed">>}
    after Wait ->
        case erlang:port_info(Port, os_pid) of
            {os_pid, Pid} -> os:cmd("kill -9 " ++ integer_to_list(Pid));
            undefined -> ok
        end,
        catch port_close(Port),
        {error, <<"it took too long">>}
    end.
