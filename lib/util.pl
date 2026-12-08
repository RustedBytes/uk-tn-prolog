%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(util, [ nw/2, nw_g/3, nw_case/4, nw_digits/2, dbd/2, trim_spaces/2,
                  capitalize_first_letter/2, lower_text/2, words/2, unwords/2,
                  cat/2, plural_form/5, ord_w/3, digits_value/2, is_digits/1,
                  sp_join/3, cap1/2, opt/3, max_spelled/1 ]).
:- use_module(numbers).
:- use_module(chars).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Small helpers the passes share: number words in the crate's shapes,
    space handling, case changes. */

max_spelled(999999999999999999).

%  nw(+N, -Chars): number_to_words (masculine nominative; nuль for 0;
%  digit by digit above the crate's limit).
nw(N, Cs) :-
    (   max_spelled(Max), N > Max -> number_codes(N, Ds0), maplist(code_char, Ds0, Ds), dbd(Ds, Cs)
    ;   number_words(N, m, nom, Cs)
    ).
code_char(C, Ch) :- char_code(Ch, C).

nw_g(N, G, Cs) :- number_words(N, G, nom, Cs).
nw_case(N, G, C, Cs) :- number_words(N, G, C, Cs).

%  nw_digits(+DigitChars, -Chars): number_digits_or_words.
nw_digits(Ds, Cs) :- ( digits_value(Ds, N) -> nw(N, Cs) ; dbd(Ds, Cs) ).

dbd(Ds, Cs) :- digit_words(Ds, Cs).

ord_w(N, Form, Cs) :- ordinal_words(N, Form, Cs).

is_digits([D|Ds]) :- digit(D), ( Ds == [] -> true ; is_digits(Ds) ).
digits_value(Ds, N) :- is_digits(Ds), number_chars(N, Ds).

%  trim_spaces: collapse runs of ' ' and trim ' ' at both ends (crate's trim_spaces).
trim_spaces(Cs, Out) :- ts(Cs, false, T0), drop_lead(T0, T1), reverse(T1, R1), drop_lead(R1, R2), reverse(R2, Out).
ts([], _, []).
ts([C|Cs], Prev, Out) :-
    (   C == ' '
    ->  ( Prev == true -> Out = Out1 ; Out = [' '|Out1] ), ts(Cs, true, Out1)
    ;   Out = [C|Out1], ts(Cs, false, Out1)
    ).
drop_lead([' '|Cs], R) :- !, drop_lead(Cs, R).
drop_lead(Cs, Cs).

lower_text(Cs, Ls) :- lower(Cs, Ls).

%  capitalize_first_letter: first ASCII lowercase or Ukrainian letter -> upper.
capitalize_first_letter([], []).
capitalize_first_letter([C|Cs], Out) :-
    (   ( C @>= 'a', C @=< 'z' ; uk_letter(C) )
    ->  upper_char(C, U), Out = [U|Cs]
    ;   Out = [C|Out1], capitalize_first_letter(Cs, Out1)
    ).

cap1(Cs, Out) :- capitalize_first_letter(Cs, Out).

words(Cs, Ws) :- split_ws(Cs, Ws).
split_ws(Cs, Ws) :-
    skip_ws(Cs, Cs1),
    (   Cs1 == [] -> Ws = []
    ;   take_w(Cs1, W, R), Ws = [W|Ws1], split_ws(R, Ws1)
    ).
skip_ws([C|Cs], R) :- space_char(C), !, skip_ws(Cs, R).
skip_ws(Cs, Cs).
take_w([C|Cs], [C|W], R) :- \+ space_char(C), !, take_w(Cs, W, R).
take_w(Cs, [], Cs).

unwords(Ws, Cs) :- join_with(" ", Ws, Cs).

%  cat(+ListOfCharLists, -Chars)
cat(Ls, Cs) :- append(Ls, Cs).

%  sp_join(+A, +B, -C): A ++ " " ++ B, skipping empty parts.
sp_join([], B, B) :- !.
sp_join(A, [], A) :- !.
sp_join(A, B, C) :- append(A, [' '|B], C).

plural_form(N, One, Few, Many, W) :-
    M10 is N mod 10, M100 is N mod 100,
    (   M10 =:= 1, M100 =\= 11 -> W = One
    ;   M10 >= 2, M10 =< 4, \+ (M100 >= 12, M100 =< 14) -> W = Few
    ;   W = Many
    ).

%  opt(+Options, +Key, -Value): option lookup with crate defaults.
opt(Opts, K, V) :- ( memberchk(K=V0, Opts) -> V = V0 ; default_opt(K, V) ).

default_opt(expand_known_acronyms, true).
default_opt(spell_unknown_acronyms, true).
default_opt(normalize_english_words, true).
default_opt(transliterate_latin, true).
default_opt(repair_homoglyphs, true).
default_opt(validate_dates, true).
default_opt(parse_thousand_separators, true).
default_opt(normalize_network_addresses, true).
default_opt(quote_style, keep).
default_opt(range_style, compact).
default_opt(phone_style, grouped).
default_opt(symbol_style, expand).
default_opt(date_style, formal).
default_opt(colon_style, contextual).
default_opt(numeric_date_order, day_month_year).
default_opt(currency_symbol_policy, assume_common).
default_opt(input_tolerance, strict).
default_opt(asr_vocabulary, []).
default_opt(vocabulary, []).
