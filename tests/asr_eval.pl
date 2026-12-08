:- encoding(utf8).
% ASR gold-set evaluation.
%   swipl tests/asr_eval.pl [tests/asr/gold.tsv]
% Each line: Spoken <TAB> Expected [<TAB> drop]. With "drop", hesitation
% fillers are removed (fillers(drop)). Every input is also tried with ASR
% noise (apostrophes ’ / missing, capitalised first letter): same output wanted.
:- use_module('../tn').
:- initialization(main, main).

main :-
    current_prolog_flag(argv, Args),
    ( Args = [F|_] -> true ; F = 'tests/asr/gold.tsv' ),
    set_stream(user_output, encoding(utf8)),
    read_file_to_string(F, S, [encoding(utf8)]),
    split_string(S, "\n", "", Ls0), exclude(==(""), Ls0, Ls),
    foldl(case, Ls, 0-0, Ok-N),
    format("ASR gold: ~d/~d~n", [Ok, N]),
    ( Ok =:= N -> halt(0) ; halt(1) ).

case(Line, Ok0-N0, Ok-N) :-
    split_string(Line, "\t", "", [In, Exp|Rest]),
    ( Rest = ["drop"|_] -> O = [fillers(drop)] ; O = [] ),
    findall(V, variant(In, V), Vs),
    foldl(check(O, Exp), Vs, Ok0-N0, Ok-N).

check(O, Exp, In, Ok0-N0, Ok-N) :-
    N is N0 + 1,
    denormalize_asr(O, In, Out0),
    Exp1 = Exp,
    lower_first(Out0, Out), lower_first(Exp1, E),
    (   Out == E -> Ok is Ok0 + 1
    ;   Ok = Ok0, format("FAIL ~s~n  got  ~s~n  want ~s~n", [In, Out0, Exp1])
    ).

variant(In, In).
variant(In, V) :- sub_string(In, _, _, _, "'"), split_string(In, "'", "", P), atomic_list_concat(P, '’', A), atom_string(A, V).
variant(In, V) :- sub_string(In, _, _, _, "'"), split_string(In, "'", "", P), atomic_list_concat(P, '', A), atom_string(A, V).
variant(In, V) :- string_chars(In, [C|Cs]), upcase_atom(C, U), atom_chars(U, [UC]), UC \== C, string_chars(V, [UC|Cs]).

lower_first(S, L) :- string_chars(S, [C|Cs]), !, downcase_atom(C, D), atom_chars(D, [DC]), string_chars(L, [DC|Cs]).
lower_first(S, S).
