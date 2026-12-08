%% BEGIN SWI HEADER  (the Rust/Scryer loader drops this block and supplies its own imports)
:- encoding(utf8).
%% END SWI HEADER
/*  Ukrainian number words as a reversible DCG.

    The same grammar works in both directions:
      - TN : number bound    -> list of words  (phrase(cardinal(25, m, nom), Ws))
      - ITN: list of words   -> number         (phrase(cardinal(N, G, C), ["двадцять","п'ять"]))

    The grammar is written over nominative words; every terminal goes through
    w//2, which maps a nominative word to the requested case with the same
    table the ukrainian-tn crate uses (CASE_FORMS). So one grammar covers
    nominative, genitive, dative, instrumental and locative, and parsing
    recovers the case too.

    What makes the rules run backwards is that every arithmetic step works
    in both modes. Each rule checks it twice: before the words, if the number
    is already known (generation: split it into parts, fail early on the
    wrong clause), and after the words (parsing: the parts are known by then,
    so add them up). Clauses that consume words come before the empty ones,
    so parsing is greedy (longest match first).

    Portable between SWI-Prolog and Scryer Prolog: words are lists of chars
    (double_quotes = chars), no engine-specific string built-ins.
*/
%% BEGIN SWI HEADER
:- module(numbers,
          [ cardinal//3,       % ?N, ?Gender (m|f|n), ?Case (nom|gen|dat|ins|loc)
            ordinal//2,        % ?N, ?Form (see ending/3)
            hour_ordinal//2,   % ?H (0..23), ?Form
            decimal//4,        % ?Int, ?Frac, +Places, ?Case (nom|gen)
            fraction//3,       % ?Num, ?Den, ?Case
            plural_category/2, % +N, -one|few|many
            pick/5,            % +Category, One, Few, Many, -Form
            pre/2,             % +Var, :Goal  (run Goal only if Var is bound)
            number_words/4,    % +N, +Gender, +Case, -Chars   (words joined by spaces)
            ordinal_words/3,   % +N, +Form, -Chars
            digit_words/2,     % +Digits, -Chars  ("007" -> "нуль нуль сім")
            compound_prefix/2, % +N, -Chars  (5 -> "п'яти" as in п'ятирічний)
            join_words/2,      % +Words, -Chars
            ord_word/3, ending/3, combining/2, case_form/5, ord_stem/3
          ]).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER

% ---------------------------------------------------------------------------
% Convenience: whole phrases as one char list
% ---------------------------------------------------------------------------

number_words(N, G, C, Cs) :- once(phrase(cardinal(N, G, C), Ws)), join_words(Ws, Cs).
ordinal_words(N, F, Cs)   :- once(phrase(ordinal(N, F), Ws)), join_words(Ws, Cs).

join_words([], []).
join_words([W], W) :- !.
join_words([W|Ws], Cs) :- join_words(Ws, Rest), append(W, [' '|Rest], Cs).

digit_words(Ds, Cs) :- digit_word_list(Ds, Ws), join_words(Ws, Cs).
digit_word_list([], []).
digit_word_list([D|Ds], [W|Ws]) :- digit_name(D, W), digit_word_list(Ds, Ws).
digit_name('0', "нуль").   digit_name('1', "один").  digit_name('2', "два").
digit_name('3', "три").    digit_name('4', "чотири"). digit_name('5', "п'ять").
digit_name('6', "шість").  digit_name('7', "сім").   digit_name('8', "вісім").
digit_name('9', "дев'ять").

% ---------------------------------------------------------------------------
% Cardinals: 0 .. 999 999 999 999 999 999
% ---------------------------------------------------------------------------

cardinal(0, _, C) --> w(C, "нуль").
cardinal(N, G, C) -->
    { pre(N, card_parts(N, Qa, Tr, Bi, Mi, Th, R)) },
    scale(Qa, quadrillion, C),
    scale(Tr, trillion, C),
    scale(Bi, billion, C),
    scale(Mi, million, C),
    scale(Th, thousand, C),
    rest(R, G, C),
    { card_parts(N, Qa, Tr, Bi, Mi, Th, R) }.

%  Arithmetic helpers: if the number is bound, split it; otherwise the parts
%  are bound (they come from words), so add them up.
card_parts(N, Qa, Tr, Bi, Mi, Th, R) :-
    (   nonvar(N)
    ->  N > 0,
        R  is N mod 1000,
        Th is (N // 1000) mod 1000,
        Mi is (N // 1000000) mod 1000,
        Bi is (N // 1000000000) mod 1000,
        Tr is (N // 1000000000000) mod 1000,
        Qa is N // 1000000000000000, Qa =< 999
    ;   N is ((((Qa*1000 + Tr)*1000 + Bi)*1000 + Mi)*1000 + Th)*1000 + R, N > 0
    ).

%  pre(+Var, :Goal): run Goal now only if Var is already known.
pre(V, G) :- ( nonvar(V) -> call(G) ; true ).

rest(R, G, C) --> { pre(R, R > 0) }, under_thousand(R, G, C), { R > 0 }.
rest(0, _, _) --> [].

%  w(Case, NomWord): one terminal, in the requested case.
w(C, Nom) --> [W], { cw(Nom, C, W) }.

cw(Nom, nom, Nom).
cw(Nom, acc, W) :- nonvar(W), ( acc_form(Nom0, W) -> Nom = Nom0 ; Nom = W ).   % parsing only
cw(Nom, C, W) :-
    C \== nom, C \== acc,
    ( W = [F|_], nonvar(F) -> true ; Nom = [F|_], nonvar(F) -> true ; true ),
    cf(F, Nom, Gen, Dat, Ins, Loc),        % nominative and case forms share the first letter
    case_pick(C, Gen, Dat, Ins, Loc, W).

%  case_form(Nom, Gen, Dat, Ins, Loc): the crate's CASE_FORMS table; stored as
%  cf/6 with the first letter in front so that lookups are indexed.
case_form(Nom, Gen, Dat, Ins, Loc) :-
    ( Nom = [F|_], nonvar(F) -> true ; Gen = [F|_], nonvar(F) -> true ; true ),
    cf(F, Nom, Gen, Dat, Ins, Loc).

%  Accusative forms that differ from the nominative ("одну", "тисячу").
acc_form("одна", "одну").
acc_form("тисяча", "тисячу").

case_pick(gen, W, _, _, _, W).
case_pick(dat, _, W, _, _, W).
case_pick(ins, _, _, W, _, W).
case_pick(loc, _, _, _, W, W).

% scale(Count, Scale, Case): "дві тисячі", "п'яти мільйонів", ...
scale(1, thousand, C) --> w(C, "тисяча").       % "тисяча", not "одна тисяча"
scale(K, S, C) -->
    { pre(K, scale_count(S, K)), scale_gender(S, G) },
    under_thousand(K, G, C),
    { scale_count(S, K) },
    { plural_category(K, Cat), scale_forms(S, One, Few, Many), pick(Cat, One, Few, Many, Nom) },
    w(C, Nom).
scale(0, _, _) --> [].

scale_count(S, K) :- K > 0, ( S == thousand -> K =\= 1 ; true ).  % 1 000: see above

scale_gender(thousand,    f).
scale_gender(million,     m).
scale_gender(billion,     m).
scale_gender(trillion,    m).
scale_gender(quadrillion, m).

scale_forms(thousand,    "тисяча",      "тисячі",      "тисяч").
scale_forms(million,     "мільйон",     "мільйони",    "мільйонів").
scale_forms(billion,     "мільярд",     "мільярди",    "мільярдів").
scale_forms(trillion,    "трильйон",    "трильйони",   "трильйонів").
scale_forms(quadrillion, "квадрильйон", "квадрильйони","квадрильйонів").

pick(one,  W, _, _, W).
pick(few,  _, W, _, W).
pick(many, _, _, W, W).

%  plural_category(+N, -Cat): which noun form follows N.
plural_category(N, Cat) :-
    M100 is N mod 100, M10 is N mod 10,
    (   M100 >= 11, M100 =< 14 -> Cat = many
    ;   M10 =:= 1              -> Cat = one
    ;   M10 >= 2, M10 =< 4     -> Cat = few
    ;                             Cat = many
    ).

under_thousand(N, G, C) -->
    { pre(N, ut_parts(N, H, T)) },
    hundreds(H, C),
    under_hundred(T, G, C),
    { ut_parts(N, H, T) }.

ut_parts(N, H, T) :-
    ( nonvar(N) -> H is N // 100, T is N mod 100, H =< 9 ; N is H*100 + T ).

hundreds(H, C) --> { pre(H, (H > 0, hundred(H, W))) }, w(C, W), { hundred(H, W) }.
hundreds(0, _) --> [].

under_hundred(N, G, C) -->                       % 21..99 with a units part
    { pre(N, (tu(N, T, U), tens(T, TW))) },
    w(C, TW), { tens(T, TW) },
    unit(U, G, C),
    { tu(N, T, U) }.
under_hundred(N, _, C) -->                       % 20, 30, ... 90
    { pre(N, (N mod 10 =:= 0, T is N // 10, T >= 2, T =< 9, tens(T, TW))) },
    w(C, TW), { tens(T, TW), N is T*10 }.
under_hundred(N, _, C) -->                       % 10..19
    { pre(N, (N >= 10, N =< 19, teen(N, W))) }, w(C, W), { teen(N, W) }.
under_hundred(N, G, C) -->                       % 1..9
    { pre(N, (N >= 1, N =< 9)) }, unit(N, G, C).
under_hundred(0, _, _) --> [].

tu(N, T, U) :-
    (   nonvar(N) -> T is N // 10, U is N mod 10, T >= 2, T =< 9, U >= 1
    ;   N is T*10 + U
    ).

unit(N, G, C) --> { pre(N, unit_word(N, G, W)) }, w(C, W), { unit_word(N, G, W) }.

%  unit_word(N, Gender, NomWord). Gender stays unbound where it does not matter.
unit_word(1, m, "один").
unit_word(1, f, "одна").
unit_word(1, n, "одне").
unit_word(2, G, "два") :- dif(G, f).
unit_word(2, f, "дві").
unit_word(3, _, "три").
unit_word(4, _, "чотири").
unit_word(5, _, "п'ять").
unit_word(6, _, "шість").
unit_word(7, _, "сім").
unit_word(8, _, "вісім").
unit_word(9, _, "дев'ять").

teen(10, "десять").       teen(11, "одинадцять").    teen(12, "дванадцять").
teen(13, "тринадцять").   teen(14, "чотирнадцять").  teen(15, "п'ятнадцять").
teen(16, "шістнадцять").  teen(17, "сімнадцять").    teen(18, "вісімнадцять").
teen(19, "дев'ятнадцять").

tens(2, "двадцять").   tens(3, "тридцять").  tens(4, "сорок").
tens(5, "п'ятдесят").  tens(6, "шістдесят"). tens(7, "сімдесят").
tens(8, "вісімдесят"). tens(9, "дев'яносто").

hundred(1, "сто").       hundred(2, "двісті").   hundred(3, "триста").
hundred(4, "чотириста"). hundred(5, "п'ятсот").  hundred(6, "шістсот").
hundred(7, "сімсот").    hundred(8, "вісімсот"). hundred(9, "дев'ятсот").

%  case_form(Nominative, Genitive, Dative, Instrumental, Locative)
%  as in the crate's CASE_FORMS, plus "одне" (neuter "one").
cf('н', "нуль",   "нуля",   "нулю",   "нулем",  "нулі").
cf('о', "один",   "одного", "одному", "одним",  "одному").
cf('о', "одне",   "одного", "одному", "одним",  "одному").
cf('о', "одна",   "однієї", "одній",  "однією", "одній").
cf('д', "два",    "двох",   "двом",   "двома",  "двох").
cf('д', "дві",    "двох",   "двом",   "двома",  "двох").
cf('т', "три",    "трьох",  "трьом",  "трьома", "трьох").
cf('ч', "чотири", "чотирьох", "чотирьом", "чотирма", "чотирьох").
cf('п', "п'ять",  "п'яти",  "п'яти",  "п'ятьма", "п'яти").
cf('ш', "шість",  "шести",  "шести",  "шістьма", "шести").
cf('с', "сім",    "семи",   "семи",   "сьома",   "семи").
cf('в', "вісім",  "восьми", "восьми", "вісьмома", "восьми").
cf('д', "дев'ять", "дев'яти", "дев'яти", "дев'ятьма", "дев'яти").
cf('д', "десять", "десяти", "десяти", "десятьма", "десяти").
cf('о', "одинадцять", "одинадцяти", "одинадцяти", "одинадцятьма", "одинадцяти").
cf('д', "дванадцять", "дванадцяти", "дванадцяти", "дванадцятьма", "дванадцяти").
cf('т', "тринадцять", "тринадцяти", "тринадцяти", "тринадцятьма", "тринадцяти").
cf('ч', "чотирнадцять", "чотирнадцяти", "чотирнадцяти", "чотирнадцятьма", "чотирнадцяти").
cf('п', "п'ятнадцять", "п'ятнадцяти", "п'ятнадцяти", "п'ятнадцятьма", "п'ятнадцяти").
cf('ш', "шістнадцять", "шістнадцяти", "шістнадцяти", "шістнадцятьма", "шістнадцяти").
cf('с', "сімнадцять", "сімнадцяти", "сімнадцяти", "сімнадцятьма", "сімнадцяти").
cf('в', "вісімнадцять", "вісімнадцяти", "вісімнадцяти", "вісімнадцятьма", "вісімнадцяти").
cf('д', "дев'ятнадцять", "дев'ятнадцяти", "дев'ятнадцяти", "дев'ятнадцятьма", "дев'ятнадцяти").
cf('д', "двадцять", "двадцяти", "двадцяти", "двадцятьма", "двадцяти").
cf('т', "тридцять", "тридцяти", "тридцяти", "тридцятьма", "тридцяти").
cf('с', "сорок",  "сорока", "сорока", "сорока",  "сорока").
cf('п', "п'ятдесят", "п'ятдесяти", "п'ятдесяти", "п'ятдесятьма", "п'ятдесяти").
cf('ш', "шістдесят", "шістдесяти", "шістдесяти", "шістдесятьма", "шістдесяти").
cf('с', "сімдесят", "сімдесяти", "сімдесяти", "сімдесятьма", "сімдесяти").
cf('в', "вісімдесят", "вісімдесяти", "вісімдесяти", "вісімдесятьма", "вісімдесяти").
cf('д', "дев'яносто", "дев'яноста", "дев'яноста", "дев'яноста", "дев'яноста").
cf('с', "сто",    "ста",    "ста",    "ста",     "ста").
cf('д', "двісті", "двохсот", "двомстам", "двомастами", "двохстах").
cf('т', "триста", "трьохсот", "трьомстам", "трьомастами", "трьохстах").
cf('ч', "чотириста", "чотирьохсот", "чотирьомстам", "чотирмастами", "чотирьохстах").
cf('п', "п'ятсот", "п'ятисот", "п'ятистам", "п'ятьмастами", "п'ятистах").
cf('ш', "шістсот", "шестисот", "шестистам", "шістьмастами", "шестистах").
cf('с', "сімсот", "семисот", "семистам", "сьомастами", "семистах").
cf('в', "вісімсот", "восьмисот", "восьмистам", "вісьмомастами", "восьмистах").
cf('д', "дев'ятсот", "дев'ятисот", "дев'ятистам", "дев'ятьмастами", "дев'ятистах").
cf('т', "тисяча", "тисячі", "тисячі", "тисячею", "тисячі").
cf('т', "тисячі", "тисяч",  "тисячам", "тисячами", "тисячах").
cf('т', "тисяч",  "тисяч",  "тисячам", "тисячами", "тисячах").
cf('м', "мільйон", "мільйона", "мільйону", "мільйоном", "мільйоні").
cf('м', "мільйони", "мільйонів", "мільйонам", "мільйонами", "мільйонах").
cf('м', "мільйонів", "мільйонів", "мільйонам", "мільйонами", "мільйонах").
cf('м', "мільярд", "мільярда", "мільярду", "мільярдом", "мільярді").
cf('м', "мільярди", "мільярдів", "мільярдам", "мільярдами", "мільярдах").
cf('м', "мільярдів", "мільярдів", "мільярдам", "мільярдами", "мільярдах").
cf('т', "трильйон", "трильйона", "трильйону", "трильйоном", "трильйоні").
cf('т', "трильйони", "трильйонів", "трильйонам", "трильйонами", "трильйонах").
cf('т', "трильйонів", "трильйонів", "трильйонам", "трильйонами", "трильйонах").
cf('к', "квадрильйон", "квадрильйона", "квадрильйону", "квадрильйоном", "квадрильйоні").
cf('к', "квадрильйони", "квадрильйонів", "квадрильйонам", "квадрильйонами", "квадрильйонах").
cf('к', "квадрильйонів", "квадрильйонів", "квадрильйонам", "квадрильйонами", "квадрильйонах").

% ---------------------------------------------------------------------------
% Ordinals: only the last word is ordinal ("дві тисячі двадцять четвертого").
% Round thousands are one compound word ("двохтисячного").
% ---------------------------------------------------------------------------

ordinal(0, F) --> [W], { ord_word(0, F, W) }.
ordinal(N, F) -->
    { pre(N, ord_parts(N, Th, R)) },
    scale(Th, thousand, nom),
    ord_under_thousand(R, F),
    { ord_parts(N, Th, R) }.
ordinal(N, F) -->                                  % 1000, 2000, ... 999000
    { pre(N, (N mod 1000 =:= 0, Th is N // 1000, Th >= 1, Th =< 999)) },
    [W], { thousand_ordinal(Th, F, W), N is Th*1000 }.

ord_parts(N, Th, R) :-
    (   nonvar(N) -> Th is N // 1000, R is N mod 1000, Th =< 999, R >= 1
    ;   N is Th*1000 + R, R >= 1
    ).

ord_under_thousand(N, F) -->                       % "сто двадцять третій"
    { pre(N, out_parts(N, H, T)) },
    hundreds(H, nom),
    ord_under_hundred(T, F),
    { out_parts(N, H, T) }.
ord_under_thousand(N, F) -->                       % "сотий", "двохсотий"
    { pre(N, (N mod 100 =:= 0, H is N // 100, H >= 1, H =< 9)) },
    [W], { ord_word(N, F, W), N mod 100 =:= 0 }.

out_parts(N, H, T) :-
    (   nonvar(N) -> H is N // 100, T is N mod 100, H =< 9, T >= 1
    ;   N is H*100 + T, T >= 1
    ).

ord_under_hundred(N, F) -->                        % "двадцять четвертий"
    { pre(N, tu(N, T, U)) },
    [TW], { tens(T, TW) },
    [W], { ord_word(U, F, W), tu(N, T, U) }.
ord_under_hundred(N, F) -->                        % 1..20, 30, ... 90
    [W], { ord_word(N, F, W), N < 100 }.

%  Hours of the day as feminine ordinals (agreeing with "година").
hour_ordinal(H, F) --> { pre(H, H =< 23) }, ord_under_hundred(H, F), { H =< 23 }.

%  ord_word(N, Form, Word): stem + ending, reversible via append/3.
ord_word(N, F, W) :-
    (   nonvar(W)                                  % parse: stem as a prefix first
    ->  ord_stem(N, Stem, Type), append(Stem, End, W), ending(Type, F, End)
    ;   ord_stem(N, Stem, Type), ending(Type, F, End), append(Stem, End, W)
    ).

thousand_ordinal(K, F, W) :-                       % parse: split the compound
    nonvar(W), !,
    append(Prefix, Rest, W),
    append("тисячн", E, Rest),
    ending(hard, F, E),
    (   Prefix == [] -> K = 1
    ;   thousand_prefix_ix(Prefix, K0) -> K = K0
    ).
thousand_ordinal(K, F, W) :-                       % generate: "двох"+"тисячн"+"ого"
    thousand_prefix(K, P),
    ending(hard, F, E),
    append("тисячн", E, Tail),
    append(P, Tail, W).

thousand_prefix(1, []) :- !.
thousand_prefix(K, P) :-
    once(phrase(cardinal(K, f, gen), Ws)),
    append(Ws, P).

%  Prefix -> count, built on first use ("двох" -> 2, "п'ятдесятитрьох" ...).
:- dynamic(thousand_prefix_built/0).
:- dynamic(thousand_prefix_fact/2).
thousand_prefix_ix(P, K) :-
    (   thousand_prefix_built -> true
    ;   forall(between(2, 999, K1), ( thousand_prefix(K1, P1), assertz(thousand_prefix_fact(P1, K1)) )),
        assertz(thousand_prefix_built)
    ),
    thousand_prefix_fact(P, K), !.

%  Adjective endings, as in the crate's ENDINGS / SOFT_ENDINGS tables.
ending(hard, nom_m, "ий").   ending(soft, nom_m, "ій").
ending(hard, nom_n, "е").    ending(soft, nom_n, "є").
ending(hard, nom_f, "а").    ending(soft, nom_f, "я").
ending(hard, nom_pl, "і").   ending(soft, nom_pl, "і").
ending(hard, gen,   "ого").  ending(soft, gen,   "ього").
ending(hard, dat,   "ому").  ending(soft, dat,   "ьому").
ending(hard, loc,   "ому").  ending(soft, loc,   "ьому").
ending(hard, pl,    "их").   ending(soft, pl,    "іх").
ending(hard, acc_f, "у").    ending(soft, acc_f, "ю").
ending(hard, gen_f, "ої").   ending(soft, gen_f, "ьої").
ending(hard, dat_f, "ій").   ending(soft, dat_f, "ій").
ending(hard, ins,   "им").   ending(soft, ins,   "ім").
ending(hard, ins_f, "ою").   ending(soft, ins_f, "ьою").
ending(hard, ins_pl, "ими"). ending(soft, ins_pl, "іми").
ending(hard, loc_f, "ій").   ending(soft, loc_f, "ій").
ending(hard, prep,  "ому").  ending(soft, prep,  "ьому").
ending(hard, loc_pl, "их").  ending(soft, loc_pl, "іх").

ord_stem(0,  "нульов",        hard).
ord_stem(1,  "перш",          hard).
ord_stem(2,  "друг",          hard).
ord_stem(3,  "трет",          soft).
ord_stem(4,  "четверт",       hard).
ord_stem(5,  "п'ят",          hard).
ord_stem(6,  "шост",          hard).
ord_stem(7,  "сьом",          hard).
ord_stem(8,  "восьм",         hard).
ord_stem(9,  "дев'ят",        hard).
ord_stem(10, "десят",         hard).
ord_stem(11, "одинадцят",     hard).
ord_stem(12, "дванадцят",     hard).
ord_stem(13, "тринадцят",     hard).
ord_stem(14, "чотирнадцят",   hard).
ord_stem(15, "п'ятнадцят",    hard).
ord_stem(16, "шістнадцят",    hard).
ord_stem(17, "сімнадцят",     hard).
ord_stem(18, "вісімнадцят",   hard).
ord_stem(19, "дев'ятнадцят",  hard).
ord_stem(20, "двадцят",       hard).
ord_stem(30, "тридцят",       hard).
ord_stem(40, "сороков",       hard).
ord_stem(50, "п'ятдесят",     hard).
ord_stem(60, "шістдесят",     hard).
ord_stem(70, "сімдесят",      hard).
ord_stem(80, "вісімдесят",    hard).
ord_stem(90, "дев'яност",     hard).
ord_stem(100, "сот",          hard).
ord_stem(200, "двохсот",      hard).
ord_stem(300, "трьохсот",     hard).
ord_stem(400, "чотирьохсот",  hard).
ord_stem(500, "п'ятисот",     hard).
ord_stem(600, "шестисот",     hard).
ord_stem(700, "семисот",      hard).
ord_stem(800, "восьмисот",    hard).
ord_stem(900, "дев'ятисот",   hard).

% ---------------------------------------------------------------------------
% Decimals and fractions (the crate's decimal_to_words / say_fraction)
%   decimal(Int, Frac, Places, nom): "дві цілих і п'ять десятих"
%   decimal(Int, Frac, Places, gen): "двох цілих і п'яти десятих"
% ---------------------------------------------------------------------------

decimal(I, F, P, C) -->
    cardinal(I, f, C), [Whole], { whole_word(C, I, Whole) },
    ["і"],
    cardinal(F, f, C), [Place], { place_word(C, P, F, Place) }.

whole_word(C, I, W) :-
    ( I mod 10 =:= 1, I mod 100 =\= 11 -> one_whole(C, W) ; W = "цілих" ).
one_whole(nom, "ціла").
one_whole(gen, "цілої").

place_word(C, P, F, W) :-
    place(P, NomSg, GenSg, Pl),
    (   F mod 10 =:= 1, F mod 100 =\= 11
    ->  ( C == gen -> W = GenSg ; W = NomSg )
    ;   W = Pl
    ).

place(1, "десята",        "десятої",        "десятих").
place(2, "сота",          "сотої",          "сотих").
place(3, "тисячна",       "тисячної",       "тисячних").
place(4, "десятитисячна", "десятитисячної", "десятитисячних").
place(5, "стотисячна",    "стотисячної",    "стотисячних").
place(6, "мільйонна",     "мільйонної",     "мільйонних").

%  "3/4" -> "три четвертих", "1/2" -> "одна друга".
fraction(Num, Den, C) -->
    cardinal(Num, f, C),
    { pre(Num, ( Num mod 10 =:= 1, Num mod 100 =\= 11 -> F = nom_f ; F = pl )) },
    ordinal(Den, F),
    { ( Num mod 10 =:= 1, Num mod 100 =\= 11 -> F == nom_f ; F == pl ) }.

% ---------------------------------------------------------------------------
% Combining forms: 5 -> "п'яти" (п'ятирічний), 2 -> "дво" (двоповерховий)
% ---------------------------------------------------------------------------

compound_prefix(N, Cs) :-
    once(phrase(cardinal(N, m, nom), Ws)),
    maplist(prefix_form, Ws, Ps),
    append(Ps, Cs).

prefix_form(W, P) :- ( combining(W, P0) -> P = P0 ; P = W ).

combining("один", "одно").  combining("одна", "одно").  combining("два", "дво").
combining("дві", "дво").     combining("три", "три").
combining("чотири", "чотири"). combining("п'ять", "п'яти"). combining("шість", "шести").
combining("сім", "семи").   combining("вісім", "восьми"). combining("дев'ять", "дев'яти").
combining("десять", "десяти"). combining("одинадцять", "одинадцяти").
combining("дванадцять", "дванадцяти"). combining("тринадцять", "тринадцяти").
combining("чотирнадцять", "чотирнадцяти"). combining("п'ятнадцять", "п'ятнадцяти").
combining("шістнадцять", "шістнадцяти"). combining("сімнадцять", "сімнадцяти").
combining("вісімнадцять", "вісімнадцяти"). combining("дев'ятнадцять", "дев'ятнадцяти").
combining("двадцять", "двадцяти"). combining("тридцять", "тридцяти").
combining("сорок", "сорока"). combining("п'ятдесят", "п'ятдесяти").
combining("шістдесят", "шістдесяти"). combining("сімдесят", "сімдесяти").
combining("вісімдесят", "вісімдесяти"). combining("дев'яносто", "дев'яносто").
combining("сто", "сто"). combining("двісті", "двохсот"). combining("триста", "трьохсот").
combining("чотириста", "чотирьохсот"). combining("п'ятсот", "п'ятисот").
combining("шістсот", "шестисот"). combining("сімсот", "семисот").
combining("вісімсот", "восьмисот"). combining("дев'ятсот", "дев'ятисот").
combining("тисяча", "тисячо"). combining("тисячі", "тисячо"). combining("тисяч", "тисячо").
