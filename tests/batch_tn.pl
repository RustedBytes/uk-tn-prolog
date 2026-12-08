:- encoding(utf8).
% Reads lines from stdin, prints normalize_preset(Preset, Line) per line.
% Usage: swipl tests/batch_tn.pl [default|tts_friendly|conservative|search_indexing]
:- use_module('../tn').
:- initialization(main, main).
main :-
    current_prolog_flag(argv, Argv), ( Argv = [P0|_] -> atom_string(P, P0) ; P = default ),
    atom_string(Preset, P),
    set_stream(user_input, encoding(utf8)), set_stream(user_output, encoding(utf8)),
    repeat,
    read_line_to_string(user_input, L),
    (   L == end_of_file -> !
    ;   (   catch(call_with_time_limit(30, normalize_preset(Preset, L, T)), E, (print_message(error, E), T = "<ERROR>"))
        ->  true ; T = "<FAILED>" ),
        format("~s~n", [T]), flush_output, fail
    ).
