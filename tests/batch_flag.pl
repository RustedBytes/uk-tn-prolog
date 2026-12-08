:- encoding(utf8).
% Reads lines, prints flag_uncertain spans as start:stop:Category:Severity:reason | ...
:- use_module('../tn').
:- initialization(main, main).
main :-
    set_stream(user_input, encoding(utf8)), set_stream(user_output, encoding(utf8)),
    repeat, read_line_to_string(user_input, L),
    (   L == end_of_file -> !
    ;   ( catch(flag_uncertain(L, Spans), E, (print_message(error, E), Spans = [])) -> true ; Spans = [] ),
        maplist(fmt, Spans, Parts), atomic_list_concat(Parts, ' | ', Line),
        format("~w~n", [Line]), flush_output, fail
    ).
fmt(span(S, E, _, R, C, V), A) :- camel(C, CC), camel(V, VC), format(atom(A), "~d:~d:~w:~w:~s", [S, E, CC, VC, R]).
camel(A, C) :- atomic_list_concat(Ps, '_', A), maplist(cap, Ps, Cs), atomic_list_concat(Cs, C).
cap(P, C) :- atom_chars(P, [F|R]), upcase_atom(F, U), atom_chars(U, [UF]), atom_chars(C, [UF|R]).
