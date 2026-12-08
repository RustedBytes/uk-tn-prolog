%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(ranges, [ normalize_ranges/3 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/lexicon').
:- use_module('../lib/patterns').
:- use_module('../lib/readers').
:- use_module(context).
:- use_module(units).
:- set_prolog_flag(double_quotes, chars).
:- thread_local(rg_nsn/2).
%% END SWI HEADER
/*  Port of passes/ranges.rs: temperature, measurement, currency, percent,
    year, time, fraction and bare number ranges ("5-7 кг", "від 5 до 7"). */

rg_num(M, I, N) :- m_cap(M, I, D), digits_value(D, N).

number_re("(?:\\+|-|−|–|—)?(?:\\d+(?:[.,]\\d+)?|[.,]\\d+)").
separator_re("(?:-|−|‐|‑|‒|–|—|…)").
prefix_re("(^|[\\s(\\[{:;,.!?=]|(?:[-–—]\\s+))").
number_boundary("(?![\\d:/+\\-−–—])(?![.,]\\d)").
not_letter_re("(?![A-Za-zА-Яа-яЄєІіЇїҐґ])").

%  governed(+Style, +Match, +Explicit, -Context)
governed(Style, M, Explicit, Ctx) :-
    (   ( Style \== from_to ; Explicit == true ) -> Ctx = none
    ;   m_prefix(M, P), m_cap(M, 1, G1), append(P, G1, T), preceding_word(T, W),
        ( W == "від" -> Ctx = from ; W == "до" -> Ctx = to ; W == "близько" -> Ctx = near
        ; W == "на" -> Ctx = on ; ( W == "в" ; W == "у" ) -> Ctx = in ; Ctx = none )
    ).

rg_connector(Style, M, Low, High, Explicit, Out) :-
    governed(Style, M, Explicit, Ctx),
    (   Ctx == none -> range_connector(Style, Low, High, Explicit, Out)
    ;   cat([Low, "–", High], Out)
    ).

rg_case(Style, M, Explicit, Case) :-
    governed(Style, M, Explicit, Ctx),
    (   ( Style == from_to, Ctx \== on, Ctx \== in ; Explicit == true ) -> Case = gen ; Case = nom ).

:- dynamic(rg_memo/2).
rm(K, G, V) :- ( rg_memo(K, V0) -> V = V0 ; call(G, V0), assertz(rg_memo(K, V0)), V = V0 ).

%  Builds patterns from named pieces: atoms are looked up, char lists kept.
pat(Parts, P) :- maplist(piece, Parts, Ps), append(Ps, P).
piece(prefix, P) :- !, prefix_re(P).
piece(number, P) :- !, number_re(P).
piece(sep, P) :- !, separator_re(P).
piece(nb, P) :- !, number_boundary(P).
piece(nl, P) :- !, not_letter_re(P).
piece(temp, P) :- !, temperature_unit_pattern(P).
piece(tb, P) :- !, number_boundary(A), not_letter_re(B), append(A, B, P).
piece(unit, P) :- !, unit_alt(P).
piece(cur, P) :- !, currency_token_alt(P).
piece(notdate, P) :- !, month_alt(MA), append(["(?!\\s+(?:", MA, ")(?:\\s|$))"], P).
piece(P, P).

%  A number, a separator and another number in a row (what a pattern with
%  number-sep-number needs); the answer is kept for the last text asked about.
:- dynamic(rg_nsn/2).
num_sep_num(T) :-
    (   rg_nsn(T0, B), T0 == T -> true
    ;   ( re_test("\\d\\s*(?:-|−|‐|‑|‒|–|—|…)\\s*[+\\-−–—]?[.,]?\\d", T) -> B = true ; B = false ),
        retractall(rg_nsn(_, _)), assertz(rg_nsn(T, B))
    ),
    B == true.

rs(Key, Parts, T0, Cb, Out) :-
    (   rs_possible(Parts, T0) -> rm(Key, pat(Parts), P), re_sub(P, T0, Cb, Out)
    ;   Out = T0
    ).

%  Cheap necessary conditions: a pattern with a separator needs one of the
%  separator characters in the text, one with "від" needs "від", and so on.
rs_possible(Parts, T) :-
    \+ ( member(sep, Parts), \+ ( member(C, T), memberchk(C, "-−‐‑‒–—…") ) ),
    \+ ( append(_, [number, ")\\s*", sep, "\\s*(", number|_], Parts), \+ num_sep_num(T) ),
    \+ ( member(Lit, Parts), is_list(Lit),
          member(Tok-Need, ["від"-"від", "%"-"%", "§"-"§", "клас"-"клас", "онад"-"онад",
                            "):("-":", ")/("-"/"]),
          contains(Lit, Tok), \+ contains(T, Need) ).

normalize_ranges(S, T0, Out) :-
    rs(t1, [prefix, "від\\s+(", number, ")\\s*(", temp, ")\\s+до\\s+(", number, ")\\s*(", temp, ")", tb], T0, rg_explicit_rep_temp(S), T1),
    rs(t2, [prefix, "(", number, ")\\s*(", temp, ")\\s*", sep, "\\s*(", number, ")\\s*(", temp, ")", tb], T1, rg_rep_temp(S), T2),
    rs(t3, [prefix, "від\\s+(", number, ")\\s+до\\s+(", number, ")\\s*(", temp, ")", tb], T2, rg_temp(S, 2, 3, 4, true), T3),
    rs(t4, [prefix, "(", number, ")\\s*", sep, "\\s*(", number, ")\\s*(", temp, ")", tb], T3, rg_temp(S, 2, 3, 4, false), T4),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])(У|у|В|в)\\s+(\\d{3,4})\\s*(?:-|−|–|—)\\s*(\\d{3,4})\\s*(?:рр\\.?|роки|роках|року|років)(?![\\dа-яіїєґ])", T4, rg_prep_years, T5),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])(У|у|В|в)\\s+(\\d{4})\\s*(?:-|−|–|—)\\s*(\\d{4})(?![\\dа-яіїєґ])", T5, rg_prep_years, T6),
    re_sub("\\b((?:19|20)\\d{2})\\s*(?:-|–|—)\\s*(\\d{2})(?:-|–|—)?(х|их|і|ї)(?:\\s+(роках|років|роки))?(?![\\dА-Яа-яЄєІіЇїҐґ])", T6, rg_abbr_decade, T7),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])(У|у|В|в)\\s+((?:19|20)\\d{2})\\s*(?:-|–|—)\\s*(\\d{2})\\s*(?:рр?\\.?|роки|роках|року|років)(?![\\dа-яіїєґ])", T7, rg_abbr_prep_years, T8),
    re_sub("\\b((?:19|20)\\d{2})\\s*(?:-|–|—)\\s*(\\d{2})\\s*(?:рр?\\.?|роки|роках|року|років)(?![\\dа-яіїєґ])", T8, rg_abbr_years(S), T9),
    re_sub("\\b(\\d{3,4})\\s*(?:-|−|–|—)\\s*(\\d{3,4})\\s*(?:рр\\.?|роки)(?![а-яіїєґ])", T9, rg_years(S), T10),
    rs(t11, [prefix, "(\\d{1,2}):([0-5]\\d)(?::([0-5]\\d))?\\s*", sep, "\\s*(\\d{1,2}):([0-5]\\d)(?::([0-5]\\d))?(?![\\d:])"], T10, rg_time(S), T11),
    rs(t12, [prefix, "(\\d+)/(\\d+)\\s*", sep, "\\s*(\\d+)/(\\d+)(?![\\d/])"], T11, rg_fraction(S), T12),
    rs(t13, [prefix, "(", number, ")\\s*(", unit, ")\\s*", sep, "\\s*(", number, ")\\s*(", unit, ")", nl], T12, rg_rep_unit(S, false), T13),
    rs(t14, [prefix, "від\\s+(", number, ")\\s*(", unit, ")\\s+до\\s+(", number, ")\\s*(", unit, ")", nl], T13, rg_rep_unit(S, true), T14),
    rs(t15, [prefix, "від\\s+(", number, ")\\s+до\\s+(", number, ")\\s*(", unit, ")", nl], T14, rg_measure(S, 2, 3, 4, true), T15),
    rs(t16, [prefix, "від\\s+(", number, ")\\s*", sep, "\\s*(", number, ")\\s*(", unit, ")", nl], T15, rg_measure(S, 2, 3, 4, true), T16),
    rs(t17, [prefix, "(", number, ")\\s*", sep, "\\s*(", number, ")\\s*(", unit, ")", nl], T16, rg_measure(S, 2, 3, 4, false), T17),
    rs(t18, [prefix, "(", cur, ")\\s*(", number, ")\\s*", sep, "\\s*(", cur, ")\\s*(", number, ")", nb], T17, rg_rep_cur(S, 3, 5, 4, false, 2, 4), T18),
    rs(t19, [prefix, "(", cur, ")\\s*(", number, ")\\s*", sep, "\\s*(", number, ")", nb], T18, rg_currency(S, 3, 4, 2, false), T19),
    rs(t20, [prefix, "(", number, ")\\s*(", cur, ")\\s*", sep, "\\s*(", number, ")\\s*(", cur, ")", nl], T19, rg_rep_cur(S, 2, 4, 5, false, 3, 5), T20),
    rs(t21, [prefix, "від\\s+(", number, ")\\s*(", cur, ")\\s+до\\s+(", number, ")\\s*(", cur, ")", nl], T20, rg_rep_cur(S, 2, 4, 5, true, 3, 5), T21),
    rs(t22, [prefix, "від\\s+(", number, ")\\s+до\\s+(", number, ")\\s*(", cur, ")", nl], T21, rg_currency(S, 2, 3, 4, true), T22),
    rs(t23, [prefix, "(", number, ")\\s*", sep, "\\s*(", number, ")\\s*(", cur, ")", nl], T22, rg_currency(S, 2, 3, 4, false), T23),
    rs(t24, [prefix, "(", number, ")\\s*%\\s*", sep, "\\s*(", number, ")\\s*%(?!\\w)"], T23, rg_percent(S, false), T24),
    rs(t25, [prefix, "від\\s+(", number, ")\\s*%\\s+до\\s*(", number, ")\\s*%(?!\\w)"], T24, rg_percent(S, true), T25),
    rs(t26, [prefix, "від\\s+(", number, ")\\s+до\\s+(", number, ")\\s*%(?!\\w)"], T25, rg_percent(S, true), T26),
    rs(t27, [prefix, "від\\s+(", number, ")\\s*", sep, "\\s*(", number, ")\\s*%(?!\\w)"], T26, rg_percent(S, true), T27),
    rs(t28, [prefix, "(", number, ")\\s*", sep, "\\s*(", number, ")\\s*%(?!\\w)"], T27, rg_percent(S, false), T28),
    rs(t29, [prefix, "(?:§§|§)\\s*(\\d+)\\s*", sep, "\\s*(\\d+)(?!\\d)"], T28, rg_paragraph(S), T29),
    rs(t30, [prefix, "(\\d{1,2})\\s*", sep, "\\s*(\\d{1,2})\\s+(класах|класів)(?![А-Яа-яЄєІіЇїҐґ])"], T29, rg_grades, T30),
    rs(t31, [prefix, "від\\s+(", number, ")\\s+до\\s+(", number, ")", nb, notdate], T30, rg_bare(S, true), T31),
    rs(t32, [prefix, "від\\s+(", number, ")\\s*", sep, "\\s*(", number, ")", nb], T31, rg_bare(S, true), T32),
    rs(t33, [prefix, "(Понад|понад)\\s+(", number, ")\\s*", sep, "\\s*(", number, ")", nb], T32, rg_approx, T33),
    rs(t34, [prefix, "(", number, ")\\s*", sep, "\\s*(", number, ")", nb, notdate], T33, rg_bare(S, false), Out).

% --- temperature -----------------------------------------------------------

temperature_bound(Tok, Kind, false, W) :- !, temperature_quantity_words(Tok, Kind, nom, W).
temperature_bound(Tok, Kind, true, W) :-
    signed_number_words(Tok, gen, m, NW), scale_info(Kind, Name, _, _, _),
    temperature_range_unit(Tok, Kind, U),
    ( Name == [] -> N1 = [] ; append(" ", Name, N1) ), cat([NW, " ", U, N1], W).

rg_temp(S, LI, HI, SI, Explicit, M, R) :-
    rg_case(S, M, Explicit, Case), m_cap(M, LI, L), m_cap(M, HI, H), m_cap(M, SI, Sc),
    (   signed_number_words(L, Case, m, LW), signed_number_words(H, Case, m, HW), temperature_scale(Sc, K)
    ->  scale_info(K, Name, _, _, _), ( Name == [] -> N1 = [] ; append(" ", Name, N1) ),
        rg_connector(S, M, LW, HW, Explicit, C), temperature_range_unit(H, K, U), m_cap(M, 1, A),
        cat([A, C, " ", U, N1], R)
    ;   m_whole(M, R)
    ).

rg_explicit_rep_temp(S, M, R) :-
    m_cap(M, 3, S1), m_cap(M, 5, S2),
    (   temperature_scale(S1, K1), temperature_scale(S2, K2)
    ->  (   K1 \== K2
        ->  m_cap(M, 2, L), m_cap(M, 4, H),
            (   temperature_bound(L, K1, true, LW), temperature_bound(H, K2, true, HW)
            ->  m_cap(M, 1, A), cat([A, "від ", LW, " до ", HW], R)
            ;   m_whole(M, R)
            )
        ;   rg_temp(S, 2, 4, 5, true, M, R)
        )
    ;   m_whole(M, R)
    ).

rg_rep_temp(S, M, R) :-
    m_cap(M, 3, S1), m_cap(M, 5, S2),
    (   temperature_scale(S1, K1), temperature_scale(S2, K2)
    ->  (   K1 \== K2
        ->  ( S == from_to -> G = true ; G = false ), m_cap(M, 2, L), m_cap(M, 4, H),
            (   temperature_bound(L, K1, G, LW), temperature_bound(H, K2, G, HW)
            ->  rg_connector(S, M, LW, HW, false, C), m_cap(M, 1, A), append(A, C, R)
            ;   m_whole(M, R)
            )
        ;   rg_temp(S, 2, 4, 5, false, M, R)
        )
    ;   m_whole(M, R)
    ).

% --- years -----------------------------------------------------------------

rg_prep_years(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, P), rg_num(M, 3, Y1), rg_num(M, 4, Y2), ow(Y1, gen, W1), ow(Y2, gen, W2),
    cat([A, P, " період від ", W1, " до ", W2, " року"], R).

expanded_short_year(First, Short, Second) :-
    S0 is (First // 100) * 100 + Short, ( S0 < First -> Second is S0 + 100 ; Second = S0 ).

rg_abbr_decade(M, R) :-
    rg_num(M, 1, F), rg_num(M, 2, S0), expanded_short_year(F, S0, S),
    (   F // 100 =:= S // 100, F mod 10 =:= 0, S mod 10 =:= 0
    ->  m_cap(M, 3, Suf), ( ( Suf == "і" ; Suf == "ї" ) -> Form = nom_pl ; Form = pl ),
        ( m_matched(M, 4) -> m_cap(M, 4, YW) ; Form == nom_pl -> YW = "роки" ; YW = "роках" ),
        F1 is F mod 100, S1 is S mod 100, C is F // 100 + 1,
        ow(F1, Form, W1), ow(S1, Form, W2), ow(C, gen, CW),
        cat([W1, "–", W2, " ", YW, " ", CW, " століття"], R)
    ;   m_whole(M, R)
    ).

rg_abbr_prep_years(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, P), rg_num(M, 3, F), rg_num(M, 4, S0), expanded_short_year(F, S0, S),
    ow(F, gen, W1), ow(S, gen, W2), cat([A, P, " період від ", W1, " до ", W2, " року"], R).

rg_abbr_years(St, M, R) :-
    rg_num(M, 1, F), rg_num(M, 2, S0), expanded_short_year(F, S0, S),
    (   St == from_to -> ow(F, gen, W1), ow(S, gen, W2), cat(["від ", W1, " до ", W2, " року"], R)
    ;   ow(F, nom_m, W1), ow(S, nom_m, W2), cat([W1, "–", W2, " роки"], R)
    ).

rg_years(St, M, R) :-
    rg_num(M, 1, L), rg_num(M, 2, H),
    (   St \== from_to -> ow(L, nom_m, W1), ow(H, nom_m, W2), cat([W1, " ", W2, " роки"], R)
    ;   ow(L, gen, W1), ow(H, gen, W2), m_prefix(M, P), preceding_word(P, W),
        (   W == "на" -> cat(["період від ", W1, " до ", W2, " року"], R)
        ;   memberchk(W, ["близько", "до", "від"]) -> cat([W1, "–", W2, " року"], R)
        ;   cat(["від ", W1, " до ", W2, " року"], R)
        )
    ).

% --- time, fractions -------------------------------------------------------

clock_time_words(H, Mi, S0, Style, Out) :-
    ( S0 == none -> S = 0 ; S = S0 ),
    (   Style == from_to
    ->  ow(H, gen_f, HW), cat([HW, " години"], O1),
        ( Mi =\= 0 -> nw_case(Mi, f, gen, MW), cat([O1, " ", MW, " хвилин"], O2) ; O2 = O1 ),
        ( S =\= 0 -> nw_case(S, f, gen, SW), cat([O2, " ", SW, " секунд"], Out) ; Out = O2 )
    ;   hours_words(H, HW),
        ( Mi =\= 0 -> minutes_words(Mi, minute, MW), cat([HW, " ", MW], O1) ; O1 = HW ),
        ( S =\= 0 -> minutes_words(S, second, SW), cat([O1, " ", SW], Out) ; Out = O1 )
    ).

rg_time(St, M, R) :-
    rg_num(M, 2, H1), rg_num(M, 5, H2),
    (   H1 =< 23, H2 =< 23
    ->  rg_num(M, 3, M1), rg_num(M, 6, M2),
        ( m_matched(M, 4) -> rg_num(M, 4, S1) ; S1 = none ), ( m_matched(M, 7) -> rg_num(M, 7, S2) ; S2 = none ),
        clock_time_words(H1, M1, S1, St, L), clock_time_words(H2, M2, S2, St, H),
        range_connector(St, L, H, false, C), m_cap(M, 1, A), append(A, C, R)
    ;   m_whole(M, R)
    ).

rg_fraction(St, M, R) :-
    rg_num(M, 2, N1), rg_num(M, 3, D1), rg_num(M, 4, N2), rg_num(M, 5, D2),
    (   D1 =\= 0, D2 =\= 0
    ->  rg_say_frac(St, N1, D1, L), rg_say_frac(St, N2, D2, H), range_connector(St, L, H, false, C),
        m_cap(M, 1, A), append(A, C, R)
    ;   m_whole(M, R)
    ).
rg_say_frac(St, N, D, W) :-
    (   St \== from_to -> say_fraction(N, D, W)
    ;   ( N mod 10 =:= 1, N mod 100 =\= 11 -> F = gen_f ; F = pl ), nw_case(N, f, gen, NW), ow(D, F, DW), cat([NW, " ", DW], W)
    ).

% --- measurements ----------------------------------------------------------

rg_rep_unit(S, Explicit, M, R) :-
    m_cap(M, 3, U1), m_cap(M, 5, U2),
    ( U1 == U2 -> rg_measure(S, 2, 4, 5, Explicit, M, R) ; m_whole(M, R) ).

rg_measure(St, LI, HI, UI, Explicit, M, R) :-
    m_cap(M, UI, U), atom_chars(K, U),
    (   unit(K, _, Few, Many, _, G0)
    ->  ( G0 == f -> G = f ; G = m ), rg_case(St, M, Explicit, Case),
        m_cap(M, LI, L), m_cap(M, HI, H),
        (   signed_number_words(L, Case, G, LW), signed_number_words(H, Case, G, HW)
        ->  governed(St, M, Explicit, Ctx),
            (   ( St == compact ; Ctx == on ; Ctx == in ), Explicit \== true
            ->  take_sign(H, _, HU),
                (   ( memberchk(('.'), HU) ; memberchk((','), HU) ) -> Unit = Few
                ;   digits_value(HU, V) -> unit(K, One, _, _, _, _), plural_form(V, One, Few, Many, Unit)
                ;   Unit = Many
                )
            ;   Unit = Many
            ),
            rg_connector(St, M, LW, HW, Explicit, C), m_cap(M, 1, A), cat([A, C, " ", Unit], R)
        ;   m_whole(M, R)
        )
    ;   m_whole(M, R)
    ).

% --- currencies ------------------------------------------------------------

range_currency(Tok, Many, G) :-
    lower(Tok, L),
    (   L == "грн" -> Many = "гривень", G = f
    ;   currency(Code, Sym, _, _, _, Many0, Fem, _, _, _, _, _, _),
        ( atom_chars(Code, C0), lower(C0, L) ; Sym \== [], Tok == Sym ) -> Many = Many0, ( Fem == '1' -> G = f ; G = m )
    ).

rg_rep_cur(S, LI, HI, CI, Explicit, A1, A2, M, R) :-
    m_cap(M, A1, C1), m_cap(M, A2, C2),
    (   range_currency(C1, N1, _), range_currency(C2, N2, _), N1 == N2 -> rg_currency(S, LI, HI, CI, Explicit, M, R)
    ;   m_whole(M, R)
    ).

rg_currency(St, LI, HI, CI, Explicit, M, R) :-
    m_cap(M, CI, C),
    (   range_currency(C, Many, G), rg_case(St, M, Explicit, Case), m_cap(M, LI, L), m_cap(M, HI, H),
        signed_number_words(L, Case, G, LW), signed_number_words(H, Case, G, HW)
    ->  rg_connector(St, M, LW, HW, Explicit, Co), m_cap(M, 1, A), cat([A, Co, " ", Many], R)
    ;   m_whole(M, R)
    ).

% --- percent, paragraphs, grades, bare -------------------------------------

rg_percent(St, Explicit, M, R) :-
    rg_case(St, M, Explicit, Case), m_cap(M, 2, L), m_cap(M, 3, H),
    (   signed_number_words(L, Case, m, LW), signed_number_words(H, Case, m, HW)
    ->  governed(St, M, Explicit, Ctx),
        (   ( Ctx == on ; Ctx == in ), take_sign(H, _, HU), digits_value(HU, V)
        ->  plural_form(V, "відсоток", "відсотки", "відсотків", U)
        ;   U = "відсотків"
        ),
        rg_connector(St, M, LW, HW, Explicit, C), m_cap(M, 1, A), cat([A, C, " ", U], R)
    ;   m_whole(M, R)
    ).

rg_paragraph(St, M, R) :-
    m_cap(M, 1, A), rg_num(M, 2, L), rg_num(M, 3, H),
    (   St == from_to -> ow(L, gen, W1), ow(H, gen, W2), cat([A, "від ", W1, " до ", W2, " параграфа"], R)
    ;   nw(L, W1), nw(H, W2), cat([A, "параграфи ", W1, " ", W2], R)
    ).

rg_grades(M, R) :-
    m_prefix(M, P), m_cap(M, 1, G1), append(P, G1, T), preceding_word(T, W), m_cap(M, 4, Noun),
    rg_num(M, 2, F), rg_num(M, 3, S),
    (   ( Noun == "класах", ( W == "у" ; W == "в" ) ; Noun == "класів", W == "учнів" ), F =\= 0, S =\= 0
    ->  ow(F, pl, W1), ow(S, pl, W2), cat([G1, W1, "–", W2, " ", Noun], R)
    ;   m_whole(M, R)
    ).

rg_approx(M, R) :-
    m_cap(M, 3, L), m_cap(M, 4, H),
    (   signed_number_words(L, nom, m, LW), signed_number_words(H, nom, m, HW)
    ->  m_cap(M, 1, A), m_cap(M, 2, P), cat([A, P, " ", LW, " чи ", HW], R)
    ;   m_whole(M, R)
    ).

rg_bare(St, Explicit, M, R) :-
    m_cap(M, 2, L), m_cap(M, 3, H),
    (   Explicit \== true, length(L, 4), length(H, LH), LH =< 2, digits_value(L, Y), Y >= 1000, Y =< 2999
    ->  m_whole(M, R)
    ;   governed(St, M, Explicit, Ctx), m_suffix(M, Suf),
        (   Ctx == in, append(" класах", _, Suf), digits_value(L, LV), digits_value(H, HV)
        ->  nw_case(LV, m, loc, W1), nw_case(HV, m, loc, W2), m_cap(M, 1, A), cat([A, W1, "–", W2], R)
        ;   rg_case(St, M, Explicit, Case),
            ( Ctx == in, append(" лінії", _, Suf) -> G = f ; G = m ),
            (   signed_number_words(L, Case, G, LW), signed_number_words(H, Case, G, HW)
            ->  rg_connector(St, M, LW, HW, Explicit, C), m_cap(M, 1, A), append(A, C, R)
            ;   m_whole(M, R)
            )
        )
    ).
