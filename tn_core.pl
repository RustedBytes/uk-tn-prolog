%% BEGIN SWI HEADER  (the Rust/Scryer loader drops this block and supplies its own imports)
:- encoding(utf8).
:- module(tn_core, [ normalize_chars/2, denormalize_chars/2, spoken//1, written//1, join/2,
                     ord_suffix/2, month/2, roman_chars/2, hm_gen//2 ]).
:- use_module(lib/numbers).
:- use_module(lib/lexicon).
:- use_module(lib/chars).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Ukrainian text normalization (TN) and inverse normalization (ITN)
    from one set of rules. Portable core: runs unchanged on SWI-Prolog
    (through tn.pl) and on Scryer Prolog embedded in Rust (rust/).

    Text and words are lists of chars. The lexicon comes in as facts:
        unit(KeyAtom, One, Few, Many, GenSg, Gender)   from units.tsv
        noun(FormAtom, One, Few, Many, Gender)         from counted_nouns.tsv
    Call build_index/0 once after loading them: it adds unit_ix/4, so that
    ITN can look a unit up by the word it heard instead of scanning them all.

    Both directions go through the same meaning terms:
        card(N)                     123
        time(H, M)                  14:30       "чотирнадцять годин тридцять хвилин"
        at_time(P, H, M)            о 14:30     "о чотирнадцятій годині тридцять хвилин"
        gen_time(P, H, M)           до 18:00    "до вісімнадцятої години"
        time_range(H1, M1, H2, M2)  9:00–18:00
        counted(N, Lemma)           21 година   (noun re-inflected to agree with N)
        measure(N, Key)             5 кг
        temp(Sign, Amount, Scale)   −5 °C
        percent(Amount), money(N, Sub, Places, Code), year/century/ord_noun, dec
        range(A, B, Key)            5–7 кг      (Key = none for a bare range)
        date(D, M, Y)               01.05.2024

    written//1 relates tokens   <-> term
    spoken//1  relates words    <-> term
    TN  = parse written, generate spoken
    ITN = parse spoken,  generate written
*/

% ---------------------------------------------------------------------------
% Entry points
% ---------------------------------------------------------------------------

normalize_chars(In, Out)   :- convert(written, spoken, In, Out).
denormalize_chars(In, Out) :- convert(spoken, written, In, Out).

convert(From, To, In, Out) :-
    tokens(In, Ts),
    once(phrase(transduce(From, To, Ws), Ts)),
    join(Ws, Out).

%  transduce(From, To, Out): walk the tokens; wherever From recognises
%  something, replace it with what To generates for the same term.
transduce(_, _, []) --> [].
transduce(From, To, Out) -->
    call(From, Term), !,
    { once(phrase(call(To, Term), Ws)), append(Ws, Rest, Out) },
    transduce(From, To, Rest).
transduce(From, To, [T|Rest]) -->
    [T],
    transduce(From, To, Rest).

% ---------------------------------------------------------------------------
% Written side: digits and symbols. Order = priority.
% ---------------------------------------------------------------------------

written(date(D, M, Y))     --> [T], { date_token(T, D, M, Y) }.
written(at_time(P, H, M))  --> [P, T], { loc_prep(P), time_token(T, H, M) }.
written(gen_time(P, H, M)) --> [P, T], { gen_prep(P), time_token(T, H, M) }.
written(time_range(H1, M1, H2, M2)) --> [T], { time_range_token(T, H1, M1, H2, M2) }.
written(time(H, M))        --> [T], { time_token(T, H, M) }.
written(range(A, B, K))    --> [T, U], { range_token(T, A, B), unit_key(U, K) }.
written(range(A, B, none)) --> [T], { range_token(T, A, B) }.
written(measure(N, K))     --> [T, U], { int_token(T, N), unit_key(U, K) }.
written(counted(N, L))     --> [T, W], { int_token(T, N), noun_lemma(W, L, N) }.
written(card(N))           --> [T], { int_token(T, N) }.
written(year(N, W))        --> [T, W], { int_token(T, N) }.
written(century(N, W))     --> [T, W], { roman_token(T, N) }.
written(ord_noun(N, F, W)) --> [T, W], { ordinal_token(T, N, F) }.
written(percent(X))        --> [T], { amount_token(X, A), append(A, "%", T) }.
written(temp(S, X, Sc))    --> [T, U], { signed_amount_token(S, X, T), temp_symbol(Sc, U) }.
written(measure_dec(I, F, P, K)) --> [T, U], { amount_token(dec(I, F, P), T), atom_chars(K, U) }.
written(money(N, 0, _, Code)) -->                  % "45 млн грн"
    { integer(N), member(Sc-A, [1000000000-"млрд", 1000000-"млн"]), N >= Sc, N mod Sc =:= 0, K is N // Sc, K >= 2, K < 1000 },
    [T, A, U], { number_chars(K, T), code_word(Code, U) }.
written(money(N, S, P, Code)) --> [T, U], { money_token(N, S, P, T), code_word(Code, U) }.
written(dec(I, F, P))      --> [T], { amount_token(dec(I, F, P), T) }.

%  "2,5", "0,05": the Ukrainian decimal comma, fraction zero-padded to its places.
amount_token(int(N), T) :- number_chars(N, T).
amount_token(dec(I, F, P), T) :- number_chars(I, IT), number_chars(F, FT0), pad_left(FT0, P, FT), append(IT, [(',')|FT], T).
pad_left(Cs, N, Out) :- length(Cs, L), ( L >= N -> Out = Cs ; pad_left(['0'|Cs], N, Out) ).

%  "−5", "+3", "36,6": the minus sign is U+2212, as in typeset text.
signed_amount_token(S, X, T) :-
    (   nonvar(T)
    ->  ( T = [C|A], sign_char(C, S) -> true ; S = none, A = T ), amount_token(X, A)
    ;   amount_token(X, A), ( S == none -> T = A ; sign_char(C, S), T = [C|A] )
    ).
sign_char('−', minus). sign_char(('-'), minus). sign_char(('+'), plus).
temp_symbol(c, "°C"). temp_symbol(f, "°F"). temp_symbol(k, "K").

money_token(N, 0, _, T) :- !, number_chars(N, T).
money_token(N, S, P, T) :- amount_token(dec(N, S, P), T).
code_word('UAH', "грн") :- !.
code_word(Code, W) :- atom_chars(Code, W).

%  Ordinals with the suffix that marks their form: 3-й, 5-го, 2-а.
ordinal_token(T, N, F) :- number_chars(N, D), ord_suffix(F, S), append(D, [('-')|S], T).
ord_suffix(nom_m, "й").  ord_suffix(nom_n, "е").  ord_suffix(nom_f, "а").  ord_suffix(gen, "го").
ord_suffix(dat, "му").   ord_suffix(loc, "му").   ord_suffix(ins, "м").    ord_suffix(acc_f, "у").
ord_suffix(gen_f, "ї").  ord_suffix(ins_f, "ю").  ord_suffix(loc_f, "ій"). ord_suffix(nom_pl, "і").
ord_suffix(pl, "х").

roman_token(T, N) :- roman_chars(N, T).
roman_chars(0, []) :- !.
roman_chars(N, Cs) :-
    member(V-S, [1000-"M", 900-"CM", 500-"D", 400-"CD", 100-"C", 90-"XC", 50-"L", 40-"XL",
                 10-"X", 9-"IX", 5-"V", 4-"IV", 1-"I"]),
    N >= V, !, N1 is N - V, roman_chars(N1, R), append(S, R, Cs).

int_token(T, N) :-
    (   nonvar(T)
    ->  T = [_|_], all_digits(T), number_chars(N, T)
    ;   number_chars(N, T)
    ).

all_digits([]).
all_digits([C|Cs]) :- memberchk(C, "0123456789"), all_digits(Cs).

two_digits(N, Cs) :- ( N < 10 -> number_chars(N, D), Cs = ['0'|D] ; number_chars(N, Cs) ).

range_token(T, A, B) :-
    (   nonvar(T)
    ->  dash(Dash), append(SA, [Dash|SB], T),
        int_token(SA, A), int_token(SB, B), A < B
    ;   number_chars(A, SA), number_chars(B, SB), append(SA, ['–'|SB], T)
    ).

dash('–').
dash('-').

%  "01.05.2024": exactly DD.MM.YYYY.
date_token(T, D, M, Y) :-
    (   nonvar(T)
    ->  T = [D1, D2, ('.'), M1, M2, ('.'), Y1, Y2, Y3, Y4],
        int_token([D1, D2], D), int_token([M1, M2], M), int_token([Y1, Y2, Y3, Y4], Y),
        D >= 1, D =< 31, M >= 1, M =< 12
    ;   two_digits(D, SD), two_digits(M, SM), number_chars(Y, SY),
        append(SM, [('.')|SY], T1), append(SD, [('.')|T1], T)
    ).

%  "14:30", "9:05": hour 0..23, minutes always two digits.
time_token(T, H, M) :-
    (   nonvar(T)
    ->  ( T = [H1, (':'), M1, M2], SH = [H1] ; T = [H1, H2, (':'), M1, M2], SH = [H1, H2] ),
        int_token(SH, H), int_token([M1, M2], M), H =< 23, M =< 59
    ;   ( H =:= 0 -> SH = ['0', '0'] ; number_chars(H, SH) ),
        two_digits(M, SM),
        append(SH, [(':')|SM], T)
    ).

time_range_token(T, H1, M1, H2, M2) :-
    (   nonvar(T)
    ->  dash(Dash), append(A, [Dash|B], T),
        time_token(A, H1, M1), time_token(B, H2, M2)
    ;   time_token(A, H1, M1), time_token(B, H2, M2),
        append(A, ['–'|B], T)
    ).

loc_prep(P) :- lower(P, L), memberchk(L, ["о", "об"]).
gen_prep(P) :- lower(P, L), memberchk(L, ["з", "із", "зі", "до", "від", "після"]).

unit_key(U, K) :- ( nonvar(U) -> atom_chars(K, U), unit(K, _, _, _, _, _), ! ; atom_chars(K, U) ).

%  noun_lemma(?Word, ?Lemma, +N): parse accepts any form; generate the one N needs.
noun_lemma(W, L, N) :-
    (   nonvar(W) -> atom_chars(A, W), once(noun(A, L, _, _, _))
    ;   noun_form(L, N, W, _)
    ).

% ---------------------------------------------------------------------------
% Spoken side: words. Number grammar from numbers.pl, units from the lexicon.
% ---------------------------------------------------------------------------

spoken(date(D, M, Y)) -->
    ordinal(D, nom_n), [MW], { month(M, MW) }, ordinal(Y, gen), ["року"].
spoken(at_time(P, 0, 0)) -->                     % "о 00:00" -> "опівночі"
    { nonvar(P) }, ["опівночі"].
spoken(at_time(P, H, M)) -->
    [P], { loc_prep(P) }, hour_ordinal(H, loc_f), ["годині"], minutes(M, nom).
spoken(gen_time(P, H, M)) -->
    [P], { gen_prep(P) }, hm_gen(H, M).
spoken(time_range(H1, M1, H2, M2)) -->
    ["з"], hm_gen(H1, M1), ["до"], hm_gen(H2, M2).
spoken(time(0, 0)) --> ["опівночі"].
spoken(time(H, M)) -->                             % with minutes; "N годин" alone is
    { pre(M, M > 0) },                             % read back as a duration (below)
    cardinal(H, f, nom), unit_word(H, 'год', nom, f),
    minutes(M, nom), { M > 0 }.
%  Spoken clock variants: "пів на третю" (2:30), "чверть на третю" (2:15),
%  "за чверть третя" / "без чверті три" (2:45), also after "о"/"об".
spoken(at_time(P, H, M)) --> [P], { loc_prep(P) }, clock_variant(H, M).
spoken(time(H, M)) --> clock_variant(H, M).
spoken(year(N, W))    --> ordinal(N, F), [W], { year_noun(W, F) }.
spoken(century(N, W)) --> ordinal(N, F), [W], { century_noun(W, F) }.
spoken(ord_noun(N, F, W)) --> ordinal(N, F), [W], { trigger_noun(W, F) }.
spoken(money(N, S, P, Code)) --> money(N, S, P, Code).
spoken(percent(X)) --> amount(X, G), [W], { percent_word(X, W) }, { G = m }.
%  "мінус п'ять градусів Цельсія", "тридцять шість цілих і шість десятих градуса"
spoken(temp(S, X, Sc)) -->
    sign_word(S), amount(X, m), [W], { degree_word(X, W) }, [SW], { temp_scale_word(Sc, SW) }.
spoken(measure_dec(I, F, P, K)) --> decimal(I, F, P, nom), [W], { atom_chars(A, W), unit_ix(A, gen_sg, K, _) }.
spoken(range(A, B, K)) -->
    { K \== none, unit_gender_hint(K, G) },
    ["від"], cardinal(A, G, gen), ["до"], cardinal(B, G, gen),
    unit_word(B, K, gen, G).
spoken(range(A, B, none)) -->
    ["від"], cardinal(A, _, gen), ["до"], cardinal(B, _, gen).
spoken(measure(N, K)) -->
    { unit_gender_hint(K, G) },
    cardinal(N, G, nom),
    unit_word(N, K, nom, G).
spoken(counted(N, L)) -->
    { ( nonvar(L) -> once(noun(_, L, _, _, G)) ; true ) },
    cardinal(N, G, nom),
    [W], { noun_form(L, N, W, G) }.
spoken(time(H, 0)) -->                             % generation only in practice: ITN
    cardinal(H, f, nom), unit_word(H, 'год', nom, f).  % prefers "12 год" (measure above)
spoken(dec(I, F, P)) --> decimal(I, F, P, nom).
spoken(card(N), S0, S) :-                          % guard: a lone small number word
    phrase(cardinal(N, _, nom), S0, S),            % ("один з нас") stays as it is
    ( N >= 10 -> true ; length(S0, L0), length(S, L1), L0 - L1 >= 2 ).

clock_variant(H, 30) --> ["пів", "на"], hour_ordinal(H1, acc_f), { prev_hour(H1, H) }.
clock_variant(H, 15) --> ["чверть", "на"], hour_ordinal(H1, acc_f), { prev_hour(H1, H) }.
clock_variant(H, 45) --> ( ["за", "чверть"] ; ["без", "чверті"] ),
    ( hour_ordinal(H1, nom_f) ; cardinal(H1, f, nom) ), { H1 >= 1, H1 =< 12, prev_hour(H1, H) }.
prev_hour(H1, H) :- H1 >= 1, H1 =< 12, ( H1 =:= 1 -> H = 12 ; H is H1 - 1 ).

year_noun("рік", nom_m). year_noun("року", gen). year_noun("році", loc). year_noun("роком", ins).
century_noun("століття", nom_n). century_noun("століття", gen). century_noun("столітті", loc).
century_noun("сторіччя", nom_n). century_noun("сторіччі", loc).

trigger_noun(W, F) :- memberchk(W-F, [ "клас"-nom_m, "класу"-gen, "класі"-loc, "класом"-ins,
    "місце"-nom_n, "місця"-gen, "місці"-loc, "курс"-nom_m, "курсу"-gen, "курсі"-loc,
    "поверх"-nom_m, "поверху"-gen, "поверсі"-loc, "група"-nom_f, "групи"-gen_f, "групі"-loc_f,
    "квартира"-nom_f, "квартири"-gen_f, "квартирі"-loc_f, "сторінка"-nom_f, "сторінки"-gen_f,
    "сторінці"-loc_f, "том"-nom_m, "тому"-gen, "етап"-nom_m, "етапу"-gen, "етапі"-loc,
    "раунд"-nom_m, "сезон"-nom_m, "сезону"-gen, "тур"-nom_m, "туру"-gen ]).

amount(int(N), G) --> cardinal(N, G, nom).
amount(dec(I, F, P), _) --> decimal(I, F, P, nom).
sign_word(minus) --> ["мінус"].
sign_word(plus) --> ["плюс"].
sign_word(none) --> [].
degree_word(dec(_, _, _), "градуса").
degree_word(int(N), W) :- plural_category(N, Cat), pick(Cat, "градус", "градуси", "градусів", W).
temp_scale_word(c, "Цельсія"). temp_scale_word(f, "Фаренгейта"). temp_scale_word(k, "Кельвіна").

percent_word(dec(_, _, _), "відсотка").
percent_word(int(N), W) :- plural_category(N, Cat), pick(Cat, "відсоток", "відсотки", "відсотків", W).

%  "тисяча двісті тридцять чотири гривні п'ятдесят шість копійок"
money(N, S, P, Code) -->
    cardinal(N, G, nom), [MW],
    { currency(Code, _, _, MO, MF, MM, Fem, SO, SF, SM, SFem, _, Minor),
      plural_category(N, Cat), pick(Cat, MO, MF, MM, MW), fem_gender(Fem, G), atom_number(Minor, P) },
    (   cardinal(S, G2, nom), [SW],
        { S > 0, plural_category(S, SC), pick(SC, SO, SF, SM, SW), fem_gender(SFem, G2) }
    ;   { S = 0 }
    ).
fem_gender('1', f) :- !.
fem_gender(_, G) :- ( var(G) -> true ; G \== f ).

hm_gen(H, M) --> hour_ordinal(H, gen_f), ["години"], minutes(M, gen).

minutes(M, C) --> { pre(M, M > 0) }, cardinal(M, f, C), unit_word(M, 'хв', C, f), { M > 0 }.
minutes(0, _) --> [].

unit_gender_hint(K, G) :- ( nonvar(K) -> once(unit(K, _, _, _, _, G)) ; true ).

%  The noun form after a number: "один кілограм", "два кілограми",
%  "п'ять кілограмів", "від п'яти до семи кілограмів".
unit_word(N, K, Case, G) --> [W], { unit_form(N, K, Case, G, W) }.

unit_form(N, K, Case, G, W) :-
    plural_category(N, Cat),
    column(Case, Cat, Col),
    (   nonvar(K)                                   % generate: key -> form
    ->  unit(K, One, Few, Many, GenSg, G),
        pick_column(Col, One, Few, Many, GenSg, W0), W = W0
    ;   atom_chars(A, W), unit_ix(A, Col, K, G)     % parse: form -> key
    ), !.

%  Which form follows a number: nominative by category; in the genitive
%  ("від п'яти до семи ...") singular after 1, plural otherwise.
column(nom, Cat, Cat).
column(gen, one, gen_sg).
column(gen, few, many).
column(gen, many, many).

pick_column(one,    W, _, _, _, W).
pick_column(few,    _, W, _, _, W).
pick_column(many,   _, _, W, _, W).
pick_column(gen_sg, _, _, _, W, W).

noun_form(L, N, W, G) :-
    plural_category(N, Cat),
    (   nonvar(L) -> noun(_, L, Few, Many, G)       % generate: lemma -> form
    ;   atom_chars(A, W), noun(A, L, Few, Many, G)  % parse: form -> lemma
    ),
    pick(Cat, L, Few, Many, W0), W = W0, !.

month(1, "січня").   month(2, "лютого").    month(3, "березня").
month(4, "квітня").  month(5, "травня").    month(6, "червня").
month(7, "липня").   month(8, "серпня").    month(9, "вересня").
month(10, "жовтня"). month(11, "листопада"). month(12, "грудня").

% ---------------------------------------------------------------------------
% Tokens: split on whitespace, then peel punctuation, quotes and brackets.
% ---------------------------------------------------------------------------

tokens(Cs, Ts) :- itn_words(Cs, Ws), peel_all(Ws, Ts).

itn_words(Cs, Ws) :-
    skip_space(Cs, Cs1),
    (   Cs1 == [] -> Ws = []
    ;   take_word(Cs1, W, Rest), Ws = [W|Ws1], itn_words(Rest, Ws1)
    ).

skip_space([C|Cs], R) :- space(C), !, skip_space(Cs, R).
skip_space(Cs, Cs).

take_word([C|Cs], [C|W], R) :- \+ space(C), !, take_word(Cs, W, R).
take_word(Cs, [], Cs).

space(' ').
space('\t').
space('\n').
space('\r').

%  Split leading openers ("«( ) and trailing closers (.,!?;:"») off a word.
peel_all([], []).
peel_all([W|Ws], Ts) :-
    peel(W, Ts, Ts1),
    peel_all(Ws, Ts1).

peel([O|Rest], [[O]|Ts], Tail) :-
    Rest \== [], opener(O), !,
    peel(Rest, Ts, Tail).
peel(W, Ts, Tail) :-
    append(Core, [P], W), Core \== [], closer(P), !,
    peel(Core, Ts, [[P]|Tail]).
peel(W, [W|Tail], Tail).

opener(C) :- memberchk(C, "\"«(").
closer(C) :- memberchk(C, ".,!?;:\"»)").

%  Join tokens with spaces, except after an opener and before a closer.
%  A straight quote opens and closes in turn.
join(Ws, Cs) :- join_(Ws, start, out, Cs).

join_([], _, _, []).
join_([W|Ws], Prev, Q0, Cs) :-
    token_role(W, Q0, Role, Q),
    (   ( Prev == start ; Prev == open ; Role == close ) -> Sep = []
    ;   Sep = [' ']
    ),
    append(Sep, W, Part),
    append(Part, Rest, Cs),
    join_(Ws, Role, Q, Rest).

token_role(['"'], out, open,  in)  :- !.
token_role(['"'], in,  close, out) :- !.
token_role([C], Q, open, Q)  :- memberchk(C, "«("), !.
token_role([C], Q, close, Q) :- closer(C), !.
token_role(_, Q, word, Q).
