:- encoding(utf8).
% Speed, after a warm-up pass (regexes compiled, indexes built):
%   swipl tests/bench.pl tn  PRESET < written.txt
%   swipl tests/bench.pl itn        < spoken.txt
:- use_module('../tn').
:- initialization(main, main).
main :-
    current_prolog_flag(argv, [Mode|Rest]),
    set_stream(user_input, encoding(utf8)),
    read_lines(Ls), length(Ls, N),
    (   Mode == tn -> ( Rest = [P0|_] -> atom_string(P, P0) ; P = default ), G = normalize_preset(P)
    ;   G = denormalize
    ),
    statistics(cputime, T0), forall(member(L, Ls), call(G, L, _)), statistics(cputime, T1),
    forall(member(L, Ls), call(G, L, _)), statistics(cputime, T2),
    Cold is (T1 - T0) * 1000 / N, Warm is (T2 - T1) * 1000 / N,
    format("~w: ~d lines, first pass ~2f ms/line, warm ~2f ms/line~n", [Mode, N, Cold, Warm]).
read_lines(Ls) :- read_line_to_string(user_input, L), ( L == end_of_file -> Ls = [] ; Ls = [L|T], read_lines(T) ).
