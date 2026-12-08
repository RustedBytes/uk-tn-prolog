:- encoding(utf8).
% Usage: swipl tests/batch_opt.pl 'opt:k=v,...' | 'flagopt:k=v,...'  (same spec as refcli)
:- use_module('../tn').
:- use_module('../pipeline').
:- initialization(main, main).
main :-
    current_prolog_flag(argv, [Spec0|_]), atom_string(Spec0, Spec),
    ( sub_string(Spec, 0, _, _, "flagopt:") -> Mode = flag, sub_string(Spec, 8, _, 0, Body)
    ; Mode = norm, sub_string(Spec, 4, _, 0, Body) ),
    parse_opts(Body, Opts),
    set_stream(user_input, encoding(utf8)), set_stream(user_output, encoding(utf8)),
    repeat, read_line_to_string(user_input, L),
    (   L == end_of_file -> !
    ;   ( Mode == norm -> ( catch(normalize_with(Opts, L, T), E, (print_message(error, E), T = "<ERROR>")) -> true ; T = "<FAILED>" ), format("~s~n", [T])
        ; ( catch(flag_uncertain_with(Opts, L, Sp), E, (print_message(error, E), Sp = [])) -> true ; Sp = [] ),
          maplist(fmt, Sp, Ps), atomic_list_concat(Ps, ' | ', Line), format("~w~n", [Line]) ),
        flush_output, fail
    ).
parse_opts(Body, Opts) :-
    split_string(Body, ",", "", KVs0), exclude(==(""), KVs0, KVs),
    foldl(kv, KVs, []-[], Over-Base), append(Over, Base, Opts).
kv(S, O0-B0, O-B) :-
    sub_string(S, Bf, 1, _, "="), !, sub_string(S, 0, Bf, _, K), A is Bf + 1, sub_string(S, A, _, 0, V),
    (   K == "preset" -> preset_name(V, P), preset_options(P, B), O = O0
    ;   option(K, V, Opt) -> O = [Opt|O0], B = B0
    ).
preset_name("tts", tts_friendly). preset_name("conservative", conservative).
preset_name("search", search_indexing). preset_name("default", default).
option("range", V, range_style=A) :- atom_string(A, V).
option("phone", V, phone_style=A) :- atom_string(A, V).
option("date", V, date_style=A) :- atom_string(A, V).
option("colon", V, colon_style=A) :- atom_string(A, V).
option("order", V, numeric_date_order=A) :- atom_string(A, V).
option("currency", V, currency_symbol_policy=A) :- atom_string(A, V).
option("quote", V, quote_style=A) :- atom_string(A, V).
option("tolerance", V, input_tolerance=A) :- atom_string(A, V).
option("symbols", V, symbol_style=A) :- atom_string(A, V).
option("validate", V, validate_dates=A) :- atom_string(A, V).
option("thousands", V, parse_thousand_separators=A) :- atom_string(A, V).
option("network", V, normalize_network_addresses=A) :- atom_string(A, V).
option("homoglyphs", V, repair_homoglyphs=A) :- atom_string(A, V).
option("acronyms", V, expand_known_acronyms=A) :- atom_string(A, V).
option("spell", V, spell_unknown_acronyms=A) :- atom_string(A, V).
option("english", V, normalize_english_words=A) :- atom_string(A, V).
option("translit", V, transliterate_latin=A) :- atom_string(A, V).
option("asrvocab", V, asr_vocabulary=Ws) :- split_string(V, ";", "", Ws).
option("vocab", V, vocabulary=Ps) :- split_string(V, ";", "", Items), maplist([I, K-W]>>(split_string(I, ":", "", [K, W])), Items, Ps).
fmt(span(S, E, _, R, C, V), A) :- camel(C, CC), camel(V, VC), format(atom(A), "~d:~d:~w:~w:~s", [S, E, CC, VC, R]).
camel(A, C) :- atomic_list_concat(Ps, '_', A), maplist(cap, Ps, Cs), atomic_list_concat(Cs, C).
cap(P, C) :- atom_chars(P, [F|R]), upcase_atom(F, U), atom_chars(U, [UF]), atom_chars(C, [UF|R]).
