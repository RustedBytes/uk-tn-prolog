:- encoding(utf8).
% Reads lines from stdin, prints denormalize_asr(Line) per line.
%   swipl tests/batch_asr.pl [drop]     (drop: remove hesitation fillers)
:- use_module('../tn').
:- initialization(main, main).
main :-
    current_prolog_flag(argv, Args), ( Args = [drop|_] -> O = [fillers(drop)] ; O = [] ),
    set_stream(user_input, encoding(utf8)), set_stream(user_output, encoding(utf8)),
    repeat, read_line_to_string(user_input, L),
    (   L == end_of_file -> !
    ;   ( catch(denormalize_asr(O, L, T), E, (print_message(error, E), T = "<ERROR>")) -> true ; T = "<FAILED>" ),
        format("~s~n", [T]), flush_output, fail
    ).
