:- encoding(utf8).
% Reads lines from stdin, prints denormalize(Line) per line.
:- use_module('../tn').
:- initialization(main, main).
main :-
    set_stream(user_input, encoding(utf8)), set_stream(user_output, encoding(utf8)),
    repeat, read_line_to_string(user_input, L),
    (   L == end_of_file -> !
    ;   ( catch(denormalize(L, T), E, (print_message(error, E), T = "<ERROR>")) -> true ; T = "<FAILED>" ),
        format("~s~n", [T]), flush_output, fail
    ).
