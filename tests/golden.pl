:- encoding(utf8).
% Runs the ukrainian-tn crate's golden corpora (tests/golden/*.tsv) through
% normalize/2 and reports failures. Usage: swipl tests/golden.pl [-v]
:- use_module('../tn').
:- initialization(main, main).

main :-
    current_prolog_flag(argv, Argv), ( memberchk('-v', Argv) -> V = true ; V = false ),
    set_stream(user_output, encoding(utf8)),
    Files = [ 'uktextnorm_golden.tsv'-default, 'uktextnorm_domain_golden.tsv'-default,
              'uktextnorm_coverage_golden.tsv'-default, 'uktextnorm_morphology_golden.tsv'-default,
              'uktextnorm_robust_golden.tsv'-default, 'uktextnorm_sentence_golden.tsv'-tts_friendly ],
    foldl(run_file(V), Files, 0-0, Pass-Total),
    format("TOTAL ~d/~d~n", [Pass, Total]).

run_file(V, File-Preset, P0-T0, P-T) :-
    source_file(tn:normalize(_, _), Here), file_directory_name(Here, Dir),
    atomic_list_concat([Dir, '/tests/golden/', File], Path),
    read_file_to_string(Path, S, [encoding(utf8)]),
    split_string(S, "\n", "\r", Lines),
    findall(In-Exp, ( member(L, Lines), L \== "", \+ sub_string(L, 0, 1, _, "#"),
                      split_string(L, "\t", "", Fs), row(Fs, In, Exp), In \== "input" ), Rows),
    foldl(check(V, Preset), Rows, 0, Ok), length(Rows, N),
    format("~w: ~d/~d~n", [File, Ok, N]),
    P is P0 + Ok, T is T0 + N.

row([In, Exp], In, Exp).
row([_Cat, In, Exp], In, Exp).

check(V, Preset, In-Exp, A0, A) :-
    (   catch(call_with_time_limit(20, normalize_preset(Preset, In, Out)), E, (Out = E))
    ->  true ; Out = '<failed>' ),
    (   Out == Exp -> A is A0 + 1
    ;   A = A0, ( V == true -> format("  IN:  ~s~n  GOT: ~w~n  EXP: ~s~n", [In, Out, Exp]) ; true )
    ).
