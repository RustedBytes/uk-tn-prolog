%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(patterns, [ regex_alternation/2, unit_alt/1, counted_noun_alt/1, currency_token_alt/1,
                      currency_code_alt/1, counted_oblique_alt/1, month_alt/1, pattern/2,
                      reset_patterns/0 ]).
:- use_module(lexicon).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Regex alternations built from the lexicons (patterns.rs), memoized. */

:- dynamic(pattern_memo/2).

reset_patterns :- retractall(pattern_memo(_, _)).

memo(Key, Goal, P) :-
    (   pattern_memo(Key, P0) -> P = P0
    ;   call(Goal, P0), assertz(pattern_memo(Key, P0)), P = P0
    ).

%  Longest key first (stable), regex metacharacters escaped.
regex_alternation(Keys, Pat) :-
    pt_tag(Keys, Tagged),
    pt_sort(Tagged, Sorted),
    pt_strip(Sorted, Keys1),
    maplist(pt_escape, Keys1, Esc),
    pt_join(Esc, Pat).

pt_tag([], []).
pt_tag([K|Ks], [L-K|Ts]) :- length(K, L0), L is -L0, pt_tag(Ks, Ts).
%  insertion sort, stable on equal lengths
pt_sort([], []).
pt_sort([X|Xs], S) :- pt_sort(Xs, S1), pt_insert(X, S1, S).
pt_insert(X, [], [X]).
pt_insert(L-K, [L2-K2|T], S) :- ( L =< L2 -> S = [L-K, L2-K2|T] ; S = [L2-K2|S1], pt_insert(L-K, T, S1) ).
pt_strip([], []).
pt_strip([_-K|T], [K|Ks]) :- pt_strip(T, Ks).

pt_escape([], []).
pt_escape([C|Cs], Out) :-
    (   memberchk(C, "\\-[]{}()*+?.,^$|# ") -> Out = [('\\'), C|Out1] ; Out = [C|Out1] ),
    pt_escape(Cs, Out1).

pt_join([], []).
pt_join([K], K) :- !.
pt_join([K|Ks], Out) :- pt_join(Ks, R), append(K, [('|')|R], Out).

unit_alt(P) :- memo(unit_alt, pt_unit_alt, P).
pt_unit_alt(P) :- findall(K, (unit(A, _, _, _, _, _), atom_chars(A, K)), Ks), regex_alternation(Ks, P).

counted_noun_alt(P) :- memo(counted_noun_alt, pt_noun_alt, P).
pt_noun_alt(P) :- findall(K, (noun(A, _, _, _, _), atom_chars(A, K)), Ks), regex_alternation(Ks, P).

counted_oblique_alt(P) :- memo(counted_oblique_alt, pt_oblique_alt, P).
pt_oblique_alt(P) :- findall(K, counted_oblique(K, _), Ks), regex_alternation(Ks, P).

currency_token_alt(P) :- memo(currency_token_alt, pt_currency_token_alt, P).
pt_currency_token_alt(P) :-
    findall(K, ( K = "грн"
               ; currency(Code, Sym, _, _, _, _, _, _, _, _, _, _, _),
                 ( atom_chars(Code, K) ; Sym \== [], K = Sym ) ), Ks),
    regex_alternation(Ks, A),
    append(["(?:", A, ")"], P).

currency_code_alt(P) :- memo(currency_code_alt, pt_currency_code_alt, P).
pt_currency_code_alt(P) :-
    findall(K, (currency(Code, _, _, _, _, _, _, _, _, _, _, _, _), atom_chars(Code, K)), Ks),
    regex_alternation(Ks, P).

month_alt("січня|січ\\.|лютого|лют\\.|березня|бер\\.|квітня|квіт\\.|травня|трав\\.|червня|черв\\.|липня|лип\\.|серпня|серп\\.|вересня|вер\\.|жовтня|жовт\\.|листопада|лист\\.|грудня|груд\\.|Січня|Лютого|Березня|Квітня|Травня|Червня|Липня|Серпня|Вересня|Жовтня|Листопада|Грудня").

%  pattern(+Name, -Regex): named patterns from patterns.rs that embed alternations.
pattern(Name, P) :- memo(Name, pt_build(Name), P).

pt_build(case_prep, P) :-
    unit_alt(U),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ-])(Близько|близько|Після|після|Протягом|протягом|Впродовж|впродовж|Упродовж|упродовж|Менше|менше|Більше|більше|Серед|серед|Перед|перед|Між|між|Над|над|Під|під|При|при|Без|без|Від|від|До|до|Із|із|З|з|Об|об|К|к|О|о)\\s+(\\d+)(?!\\d)(?![.,:]\\d)(?!\\s*%)(?![%–—-])(?:\\s*(",
            U, ")(\\.?))?(?![A-Za-zА-Яа-яЄєІіЇїҐґ])"], P).
pt_build(counted_ponad, P) :-
    counted_noun_alt(N),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ\\d])(Понад|понад)\\s+([1-9]\\d{0,5})\\s+(", N, ")(?![А-Яа-яЄєІіЇїҐґ])"], P).
pt_build(counted_genitive, P) :-
    counted_noun_alt(N),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ\\d])(Близько|близько|Більше|більше|Менше|менше|Серед|серед|До|до|Від|від|Без|без|Після|після|Протягом|протягом|Впродовж|впродовж|Упродовж|упродовж|Із|із)\\s+([1-9]\\d{0,5})\\s+(",
            N, ")(?![А-Яа-яЄєІіЇїҐґ])"], P).
pt_build(counted_nouns, P) :-
    counted_noun_alt(N),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ\\d/])([1-9]\\d{0,5})\\s+(", N, ")(?![А-Яа-яЄєІіЇїҐґ])"], P).
pt_build(measurements, P) :-
    unit_alt(U),
    append(["(^|[^\\d.,+\\-])([+\\-]?\\d+(?:[.,]\\d+)?)\\s*(", U, ")(\\.?)(?![A-Za-zА-Яа-яЄєІіЇїҐґ])"], P).
pt_build(oblique, P) :-
    counted_oblique_alt(O),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ])(У|у|В|в|На|на)\\s+(\\d+)\\s+(", O, ")(?![А-Яа-яЄєІіЇїҐґ])"], P).
pt_build(symbol_currency_prefix, P) :-
    currency_token_alt(C),
    append(["(", C, ")\\s*(\\d+(?:[.,]\\d+)?)\\s*((?:тис|млн|млрд|трлн)\\.?)"], P).
pt_build(symbol_currency_suffix, P) :-
    currency_token_alt(C),
    append(["(\\d+(?:[.,]\\d+)?)\\s*((?:тис|млн|млрд|трлн)\\.?)\\s*(", C, ")"], P).
pt_build(date_day_range, P) :-
    month_alt(M),
    append(["\\b(\\d{1,2})\\s*(?:-|−|–|—)\\s*(\\d{1,2})\\s+(", M, ")\\s+(\\d{3,4})(?:\\s+року(?![А-Яа-яЄєІіЇїҐґ])|\\s*р\\.(?![а-яіїєґ]))?"], P).
pt_build(date_spelled, P) :-
    month_alt(M),
    append(["\\b(\\d{1,2})\\s+(", M, ")\\s+(\\d{3,4})(?:\\s+року(?![А-Яа-яЄєІіЇїҐґ])|\\s*р\\.(?![а-яіїєґ]))?"], P).
