:- encoding(utf8).
% ITN evaluation on spoken text (e.g. the crate's TN output for a corpus).
%   swipl tests/itn_eval.pl PRESET < spoken.txt
% For every line L: W = denormalize_preset(PRESET, L), and
%   faithful:  normalize_preset(PRESET, W) == L  (TN reads the ITN output back)
%   residual:  number words left in W (not converted)
% Prints totals, then the residual lines (or all lines with -v as 2nd arg).
:- use_module('../tn').
:- use_module('../lib/numbers').
:- initialization(main, main).

main :-
    current_prolog_flag(argv, [P0|Args]), atom_string(P, P0),
    set_stream(user_input, encoding(utf8)), set_stream(user_output, encoding(utf8)),
    read_lines(Ls),
    statistics(cputime, T0),
    foldl(eval(P, Args), Ls, s(0, 0, 0), s(N, F, R)),
    statistics(cputime, T1), T is (T1 - T0) / max(N, 1),
    format("~w: ~d lines, faithful ~d, with number words left ~d, ~3f s/line~n", [P, N, F, R, T]).

read_lines(Ls) :- read_line_to_string(user_input, L), ( L == end_of_file -> Ls = [] ; Ls = [L|T], read_lines(T) ).

eval(P, Args, L, s(N0, F0, R0), s(N, F, R)) :-
    N is N0 + 1,
    ( catch(denormalize_preset(P, L, W), E, (print_message(error, E), fail)) -> true ; W = L ),
    ( catch(normalize_preset(P, W, B), _, fail), B == L -> F is F0 + 1, Ok = ok ; F = F0, Ok = 'NOT FAITHFUL' ),
    string_chars(W, WC), split_string(W, " ", ".,!?;:—()«»\"", Ws0),
    include([S]>>(string_chars(S, C), phrase(cardinal(_, _, _), [C])), Ws0, Left),
    ( Left == [] -> R = R0 ; R is R0 + 1 ),
    (   ( Args = ['-v'|_] ; Left \== [] ; Ok \== ok )
    ->  format("~s~n  => ~s   [~w~@]~n", [L, W, Ok, (Left == [] -> true ; format(", left: ~w", [Left]))])
    ;   true
    ), WC = WC.
