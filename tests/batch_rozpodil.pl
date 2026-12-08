:- encoding(utf8).
% Usage: swipl tests/batch_rozpodil.pl tokens|sentences   (start:stop:text | ...)
:- use_module('../passes/rozpodil').
:- initialization(main, main).
main :-
    current_prolog_flag(argv, [Mode|_]),
    set_stream(user_input, encoding(utf8)), set_stream(user_output, encoding(utf8)),
    repeat, read_line_to_string(user_input, L),
    (   L == end_of_file -> !
    ;   string_chars(L, Cs),
        ( Mode == tokens -> G = tokenize(Cs, Subs) ; G = split_sentences(Cs, Subs) ),
        ( catch(G, E, (print_message(error, E), Subs = [])) -> true ; Subs = [] ),
        maplist([sub(S, E1, T), A]>>(string_chars(TS, T), format(atom(A), "~d:~d:~s", [S, E1, TS])), Subs, Ps),
        atomic_list_concat(Ps, ' | ', Line), format("~w~n", [Line]), flush_output, fail
    ).
