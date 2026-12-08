%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(dates, [ normalize_dates/6, normalize_discourse_dates/2, normalize_biblical_references/2,
                   valid_date/3, month_genitive/2 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/patterns').
:- use_module('../lib/readers').
:- use_module(context).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/dates.rs: numeric, ISO and spelled dates, date ranges,
    ISO durations and weeks, years with "рік", seasons and decades. */

dt_num(M, I, N) :- m_cap(M, I, D), digits_value(D, N).

month_genitive(1, "січня"). month_genitive(2, "лютого"). month_genitive(3, "березня").
month_genitive(4, "квітня"). month_genitive(5, "травня"). month_genitive(6, "червня").
month_genitive(7, "липня"). month_genitive(8, "серпня"). month_genitive(9, "вересня").
month_genitive(10, "жовтня"). month_genitive(11, "листопада"). month_genitive(12, "грудня").

month_nominative(1, "січень"). month_nominative(2, "лютий"). month_nominative(3, "березень").
month_nominative(4, "квітень"). month_nominative(5, "травень"). month_nominative(6, "червень").
month_nominative(7, "липень"). month_nominative(8, "серпень"). month_nominative(9, "вересень").
month_nominative(10, "жовтень"). month_nominative(11, "листопад"). month_nominative(12, "грудень").

month_stem(1, "січ"). month_stem(2, "лют"). month_stem(3, "бер"). month_stem(4, "квіт").
month_stem(5, "трав"). month_stem(6, "черв"). month_stem(7, "лип"). month_stem(8, "серп").
month_stem(9, "вер"). month_stem(10, "жовт"). month_stem(11, "лист"). month_stem(12, "груд").

month_any("(?:січ(?:ень|ня|ні)?|лют(?:ий|ого|ому)?|бер(?:езень|езня|езні)?|квіт(?:ень|ня|ні)?|трав(?:ень|ня|ні)?|черв(?:ень|ня|ні)?|лип(?:ень|ня|ні)?|серп(?:ень|ня|ні)?|вер(?:есень|есня|есні)?|жовт(?:ень|ня|ні)?|лист(?:опад|опада|опаді)?|груд(?:ень|ня|ні)?)").

month_key(T, K) :- exclude(==('.'), T, T1), lower(T1, K).

%  month_name: genitive for stems and genitive tokens; anything else unchanged.
month_name(T, Out) :-
    month_key(T, K),
    (   ( month_stem(N, K) ; month_genitive(N, K) ) -> month_genitive(N, Out) ; Out = K ).
month_nom(T, Out) :-
    month_key(T, K),
    (   ( month_stem(N, K) ; month_nominative(N, K) ; month_genitive(N, K) ) -> month_nominative(N, Out) ; Out = K ).

expand_short_year(Y, V) :-
    digits_value(Y, V0), length(Y, L),
    ( L =:= 2 -> ( V0 < 50 -> V is 2000 + V0 ; V is 1900 + V0 ) ; V = V0 ).

leap(Y) :- Y mod 4 =:= 0, ( Y mod 100 =\= 0 -> true ; Y mod 400 =:= 0 ).
valid_date(D, M, Y) :-
    M >= 1, M =< 12, D >= 1,
    (   M =:= 2 -> ( leap(Y) -> Max = 29 ; Max = 28 )
    ;   memberchk(M, [4, 6, 9, 11]) -> Max = 30
    ;   Max = 31
    ),
    D =< Max.

valid_iso_week(Y, W) :-
    W >= 1, W =< 53,
    (   W =< 52 -> true
    ;   P is Y - 1, J is (P + P // 4 - P // 100 + P // 400 + 1) mod 7,
        ( J =:= 4 -> true ; J =:= 3, leap(Y) )
    ).

%  ds(Style, Validate, RangeStyle, Order)
day_words(ds(St, _, _, _), Day, Formal, W) :- digits_value(Day, D), ( St == spoken -> ow(D, gen, W) ; ow(D, Formal, W) ).

range_day_words(DS, Day, W) :- DS = ds(_, _, RS, _), ( RS == from_to -> digits_value(Day, D), ow(D, gen, W) ; day_words(DS, Day, nom_n, W) ).

dates_range_connector(ds(_, _, RS, _), Prefix, Low, High, Out) :-
    (   RS == from_to, preceding_word(Prefix, W), memberchk(W, ["на", "в", "у"]) -> cat(["період від ", Low, " до ", High], Out)
    ;   RS == from_to, preceding_word(Prefix, W), memberchk(W, ["до", "від", "близько"]) -> cat([Low, "–", High], Out)
    ;   range_connector(RS, Low, High, false, Out)
    ).

full_date_words(DS, Day, Month, Year, Forced, Out) :-
    DS = ds(_, Validate, _, _),
    digits_value(Day, D), digits_value(Month, Mo), expand_short_year(Year, Y),
    Mo >= 1, Mo =< 12,
    ( Validate == true -> valid_date(D, Mo, Y) ; true ),
    ( Forced == none -> day_words(DS, Day, nom_n, DW) ; ow(D, Forced, DW) ),
    month_genitive(Mo, MW), ow(Y, gen, YW),
    cat([DW, " ", MW, " ", YW, " року"], Out).

ordered_date_words(DS, A, B, Y, F, Out) :-
    DS = ds(_, _, _, Order),
    ( Order == month_day_year -> full_date_words(DS, B, A, Y, F, Out) ; full_date_words(DS, A, B, Y, F, Out) ).

slash_date_words(DS, A, B, Y, F, Out) :-
    DS = ds(_, _, _, Order), digits_value(A, AV), digits_value(B, BV),
    (   Order \== month_day_year, AV =< 12, BV > 12 -> full_date_words(DS, B, A, Y, F, Out)
    ;   ordered_date_words(DS, A, B, Y, F, Out)
    ).

time_words(H, Mi, S, Out) :-
    hours_words(H, HW),
    ( Mi =\= 0 -> minutes_words(Mi, minute, MW), cat([HW, " ", MW], O1) ; O1 = HW ),
    ( S \== none, S =\= 0 -> minutes_words(S, second, SW), cat([O1, " ", SW], Out) ; Out = O1 ).

normalize_dates(Style, Validate, RS, Order, T0, Out) :-
    DS = ds(Style, Validate, RS, Order),
    month_alt(MA), month_any(MANY),
    re_sub_flags("\\bP(?:(\\d+(?:[.,]\\d+)?)Y)?(?:(\\d+(?:[.,]\\d+)?)M)?(?:(\\d+(?:[.,]\\d+)?)W)?(?:(\\d+(?:[.,]\\d+)?)D)?(?:T(?:(\\d+(?:[.,]\\d+)?)H)?(?:(\\d+(?:[.,]\\d+)?)M)?(?:(\\d+(?:[.,]\\d+)?)S)?)?\\b", [i], T0, dt_duration, T1),
    re_sub_flags("\\b(\\d{4})-W(\\d{2})(?:-(\\d))?\\b", [i], T1, dt_iso_week, T2),
    re_sub("\\b(\\d{4})-(\\d{3})\\b", T2, dt_iso_ordinal, T3),
    re_sub_flags("\\b(\\d{4})-(\\d{2})-(\\d{2})[Tt ](\\d{2}):([0-5]\\d)(?::([0-5]\\d))?(?:(Z)|(?:(UTC|GMT)\\s*)?([+-])(\\d{2})(?::?(\\d{2}))?)?(?![A-Za-z0-9:+-])", [i], T3, dt_iso_datetime(DS), T4),
    append(["\\b(\\d{1,2})\\s+(", MA, ")\\s*(?:-|−|–|—)\\s*(\\d{1,2})\\s+(", MA, ")(?:\\s+(\\d{4}))?(?![\\dА-Яа-яЄєІіЇїҐґ])"], P5),
    re_sub(P5, T4, dt_cross_month(DS), T5),
    pattern(date_day_range, P6), re_sub(P6, T5, dt_day_range(DS), T6),
    append(["\\b(\\d{1,2})\\s*(?:-|−|–|—)\\s*(\\d{1,2})\\s+(", MA, ")(?!\\s+\\d{2,4})(?![А-Яа-яЄєІіЇїҐґ])"], P7),
    re_sub(P7, T6, dt_day_range_noyear(DS), T7),
    re_sub("\\b(\\d{1,2})\\.(\\d{1,2})\\.(\\d{4})\\s*(?:-|−|–|—)\\s*(\\d{1,2})\\.(\\d{1,2})\\.(\\d{4})\\b", T7, dt_numeric_range(DS), T8),
    re_sub("\\b(\\d{4})-(\\d{2})-(\\d{2})\\s*(?:-|−|–|—)\\s*(\\d{4})-(\\d{2})-(\\d{2})\\b", T8, dt_iso_range(DS), T9),
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґ])(від|до|з|із|після|станом\\s+на)\\s+(\\d{1,2})[./-](\\d{1,2})[./-](\\d{2}|\\d{4})\\b(?:\\s+(?:року|р\\.))?", [i], T9, dt_governed(DS), T10),
    re_sub("\\b(\\d{1,2})-(\\d{1,2})-(\\d{2}|\\d{4})\\b", T10, dt_ordered(DS), T11),
    re_sub("\\b(\\d{1,2})\\.(\\d{1,2})\\.(\\d{2})\\b(?:\\s+(?:року|р\\.))?", T11, dt_ordered(DS), T12),
    re_sub("\\b(\\d{1,2})/(\\d{1,2})/(\\d{2})\\b(?!/\\d)(?:\\s+(?:року|р\\.))?", T12, dt_slash(DS), T13),
    re_sub("\\b(\\d{4})/(\\d{1,2})/(\\d{1,2})\\b(?!/\\d)(?:\\s+(?:року|р\\.))?", T13, dt_ymd(DS), T14),
    re_sub("\\b(\\d{1,2})\\.(\\d{1,2})\\.(\\d{4})\\b(?:\\s+(?:року|р\\.))?", T14, dt_ordered(DS), T15),
    re_sub("\\b(\\d{1,2})/(\\d{1,2})/(\\d{4})\\b(?!/\\d)(?:\\s+(?:року|р\\.))?", T15, dt_slash(DS), T16),
    re_sub("\\b(\\d{4})-(\\d{2})-(\\d{2})\\b", T16, dt_iso_date(DS), T17),
    re_sub("\\b(\\d{4})-(0?[1-9]|1[0-2])(?!-?\\d)", T17, dt_year_month, T18),
    pattern(date_spelled, P19), re_sub_flags(P19, [i], T18, dt_spelled, T19),
    append(["\\b(\\d{1,2})\\s+(", MANY, ")(?!\\s+\\d{2,4})(?![А-Яа-яЄєІіЇїҐґ])"], P20),
    re_sub_flags(P20, [i], T19, dt_named_no_year, T20),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ])(", MANY, ")\\s+(\\d{4})(?:\\s+(?:року|р\\.)(?![А-Яа-яЄєІіЇїҐґ]))?(?!\\d)"], P21),
    re_sub_flags(P21, [i], T20, dt_named_month_year, T21),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])(У|у|В|в|До|до|Від|від|Після|після)\\s+(\\d{3,4})\\s*(?:р\\.|рік)(?![а-яіїєґ])", T21, dt_abbr_year_ctx, T22),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])(У|у|В|в)\\s+(\\d{4})\\s+роках(?![А-Яа-яЄєІіЇїҐґ])", T22, dt_decade_no_suffix, T23),
    re_sub("(^|[^\\d])(\\d{3,4})\\s+(році|року|роком|рік)(?![А-Яа-яЄєІіЇїҐґ])", T23, dt_year_word, T24),
    re_sub("(^|[^\\d])(\\d{3,4})[-–—](го|му|й|м)(?![А-Яа-яЄєІіЇїҐґ])", T24, dt_year_suffix, T25),
    re_sub("\\b(\\d{3,4})\\s*р\\.(?![а-яіїєґ])", T25, dt_year_abbr, Out).

dt_duration(M, R) :-
    findall(P, ( between(1, 7, I), m_matched(M, I), m_cap(M, I, T), dur_part(I, T, P) ), Ps),
    ( Ps == [] -> m_whole(M, R) ; unwords(Ps, R) ).

dur_forms(1, "рік", "роки", "років", "року", m).
dur_forms(2, "місяць", "місяці", "місяців", "місяця", m).
dur_forms(3, "тиждень", "тижні", "тижнів", "тижня", m).
dur_forms(4, "день", "дні", "днів", "дня", m).
dur_forms(5, "година", "години", "годин", "години", f).
dur_forms(6, "хвилина", "хвилини", "хвилин", "хвилини", f).
dur_forms(7, "секунда", "секунди", "секунд", "секунди", f).

dur_part(I, T, P) :-
    dur_forms(I, One, Few, Many, Dec, G),
    (   split_decimal(T, A, B) -> ( decimal_words(A, B, W) -> true ; W = [] ), cat([W, " ", Dec], P)
    ;   digits_value(T, V), nw_g(V, G, W), plural_form(V, One, Few, Many, F), cat([W, " ", F], P)
    ).

dt_iso_week(M, R) :-
    dt_num(M, 1, Y), dt_num(M, 2, W), ( m_matched(M, 3) -> dt_num(M, 3, D) ; D = 0 ),
    (   valid_iso_week(Y, W), D =< 7
    ->  ( D =\= 0 -> ow(D, nom_m, DW), cat([DW, " день "], Pre) ; Pre = [] ),
        ow(W, gen, WW), ow(Y, gen, YW), cat([Pre, WW, " тижня ", YW, " року"], R)
    ;   m_whole(M, R)
    ).

dt_iso_ordinal(M, R) :-
    dt_num(M, 1, Y), dt_num(M, 2, D), ( leap(Y) -> Max = 366 ; Max = 365 ),
    (   D >= 1, D =< Max -> ow(D, nom_m, DW), ow(Y, gen, YW), cat([DW, " день ", YW, " року"], R)
    ;   m_whole(M, R)
    ).

dt_iso_datetime(DS, M, R) :-
    m_cap(M, 1, Y), m_cap(M, 2, Mo), m_cap(M, 3, D), dt_num(M, 4, H),
    (   full_date_words(DS, D, Mo, Y, none, Date), H =< 23
    ->  dt_num(M, 5, Mi), ( m_matched(M, 6) -> dt_num(M, 6, S) ; S = none ),
        time_words(H, Mi, S, TW), cat([Date, " о ", TW], O1),
        (   m_matched(M, 7) -> cat([O1, " за всесвітнім координованим часом"], R)
        ;   m_matched(M, 9)
        ->  dt_num(M, 10, OH), ( m_matched(M, 11) -> dt_num(M, 11, OM) ; OM = 0 ),
            (   ( OH > 14 ; OM > 59 ; OH =:= 14, OM =\= 0 ) -> m_whole(M, R)
            ;   m_cap(M, 9, Sg), ( Sg == "+" -> SW = "плюс " ; SW = "мінус " ),
                nw(OH, OHW), plural_form(OH, "година", "години", "годин", HF),
                ( OM =\= 0 -> minutes_words(OM, minute, MW), cat([" ", MW], MW1) ; MW1 = [] ),
                cat([O1, " за часовим поясом ", SW, OHW, " ", HF, MW1], R)
            )
        ;   R = O1
        )
    ;   m_whole(M, R)
    ).

dt_cross_month(DS, M, R) :-
    dt_num(M, 1, D1), m_cap(M, 2, M1), dt_num(M, 3, D2), m_cap(M, 4, M2),
    ow(D1, gen, W1), month_name(M1, MN1), ow(D2, gen, W2), month_name(M2, MN2),
    cat([W1, " ", MN1], Low), cat([W2, " ", MN2], High),
    m_prefix(M, Pre), dates_range_connector(DS, Pre, Low, High, C),
    ( m_matched(M, 5) -> dt_num(M, 5, Y), ow(Y, gen, YW), cat([C, " ", YW, " року"], R) ; R = C ).

dt_day_range(DS, M, R) :-
    dt_num(M, 1, D1), dt_num(M, 2, D2), m_cap(M, 3, Mo), dt_num(M, 4, Y),
    ow(D1, gen, L), ow(D2, gen, H), m_prefix(M, Pre), dates_range_connector(DS, Pre, L, H, C),
    month_name(Mo, MN), ow(Y, gen, YW), cat([C, " ", MN, " ", YW, " року"], R).

dt_day_range_noyear(DS, M, R) :-
    dt_num(M, 1, D1), dt_num(M, 2, D2),
    (   D1 >= 1, D1 =< 31, D2 >= 1, D2 =< 31
    ->  DS = ds(_, _, RS, _), ( RS == from_to -> F = gen ; F = nom_n ),
        ow(D1, F, L), ow(D2, F, H), m_prefix(M, Pre), dates_range_connector(DS, Pre, L, H, C),
        m_cap(M, 3, Mo), month_name(Mo, MN), cat([C, " ", MN], R)
    ;   m_whole(M, R)
    ).

dt_numeric_range(DS, M, R) :-
    DS = ds(_, _, RS, _), ( RS == from_to -> F = gen ; F = none ),
    maplist(m_cap(M), [1, 2, 3, 4, 5, 6], [A1, B1, C1, A2, B2, C2]),
    (   ordered_date_words(DS, A1, B1, C1, F, W1), ordered_date_words(DS, A2, B2, C2, F, W2)
    ->  range_connector(RS, W1, W2, false, R)
    ;   m_whole(M, R)
    ).

dt_iso_range(DS, M, R) :-
    DS = ds(_, Validate, RS, _),
    dt_num(M, 1, Y1), dt_num(M, 2, M1), dt_num(M, 3, D1), dt_num(M, 4, Y2), dt_num(M, 5, M2), dt_num(M, 6, D2),
    (   M1 >= 1, M1 =< 12, M2 >= 1, M2 =< 12,
        ( Validate == true -> valid_date(D1, M1, Y1), valid_date(D2, M2, Y2) ; true )
    ->  m_cap(M, 3, DT1), m_cap(M, 6, DT2),
        range_day_words(DS, DT1, DW1), range_day_words(DS, DT2, DW2),
        month_genitive(M1, MN1), month_genitive(M2, MN2), ow(Y1, gen, YW1), ow(Y2, gen, YW2),
        cat([DW1, " ", MN1, " ", YW1, " року"], L), cat([DW2, " ", MN2, " ", YW2, " року"], H),
        range_connector(RS, L, H, false, R)
    ;   m_whole(M, R)
    ).

dt_governed(DS, M, R) :-
    m_whole(M, W), m_cap(M, 3, A), m_cap(M, 4, B), m_cap(M, 5, Y),
    (   ( memberchk(('/'), W) -> slash_date_words(DS, A, B, Y, gen, O) ; ordered_date_words(DS, A, B, Y, gen, O) )
    ->  m_cap(M, 1, P), m_cap(M, 2, Pr), cat([P, Pr, " ", O], R)
    ;   R = W
    ).

dt_ordered(DS, M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, B), m_cap(M, 3, Y),
    ( ordered_date_words(DS, A, B, Y, none, O) -> R = O ; m_whole(M, R) ).
dt_slash(DS, M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, B), m_cap(M, 3, Y),
    ( slash_date_words(DS, A, B, Y, none, O) -> R = O ; m_whole(M, R) ).
dt_ymd(DS, M, R) :-
    m_cap(M, 1, Y), m_cap(M, 2, Mo), m_cap(M, 3, D),
    ( full_date_words(DS, D, Mo, Y, none, O) -> R = O ; m_whole(M, R) ).

dt_iso_date(DS, M, R) :-
    DS = ds(_, Validate, _, _),
    dt_num(M, 1, Y), dt_num(M, 2, Mo), dt_num(M, 3, D),
    (   Mo >= 1, Mo =< 12, ( Validate == true -> valid_date(D, Mo, Y) ; true )
    ->  m_cap(M, 3, DT), day_words(DS, DT, nom_n, DW), month_genitive(Mo, MN), ow(Y, gen, YW),
        cat([DW, " ", MN, " ", YW, " року"], R)
    ;   m_whole(M, R)
    ).

dt_year_month(M, R) :- dt_num(M, 1, Y), dt_num(M, 2, Mo), month_nominative(Mo, MN), ow(Y, gen, YW), cat([MN, " ", YW, " року"], R).

dt_spelled(M, R) :-
    dt_num(M, 1, D), m_cap(M, 2, Mo), dt_num(M, 3, Y),
    ow(D, gen, DW), month_name(Mo, MN), ow(Y, gen, YW), cat([DW, " ", MN, " ", YW, " року"], R).

dt_named_no_year(M, R) :-
    dt_num(M, 1, D),
    (   D >= 1, D =< 31 -> ow(D, gen, DW), m_cap(M, 2, Mo), month_name(Mo, MN), cat([DW, " ", MN], R)
    ;   m_whole(M, R)
    ).

dt_named_month_year(M, R) :-
    m_cap(M, 2, S0), lower(S0, S), dt_num(M, 3, Y),
    (   month_genitive(_, S) -> month_name(S, MW)
    ;   memberchk(S, ["січні", "лютому", "березні", "квітні", "травні", "червні", "липні", "серпні",
                      "вересні", "жовтні", "листопаді", "грудні"]) -> MW = S
    ;   month_nom(S, MW)
    ),
    m_cap(M, 1, P), ow(Y, gen, YW), cat([P, MW, " ", YW, " року"], R).

dt_abbr_year_ctx(M, R) :-
    m_cap(M, 2, P0), lower(P0, P), dt_num(M, 3, Y), m_cap(M, 1, A),
    (   ( P == "у" ; P == "в" ) -> ow(Y, prep, YW), cat([A, P0, " ", YW, " році"], R)
    ;   ow(Y, gen, YW), cat([A, P0, " ", YW, " року"], R)
    ).

dt_decade_no_suffix(M, R) :- m_cap(M, 1, A), m_cap(M, 2, P), dt_num(M, 3, Y), ow(Y, loc_pl, YW), cat([A, P, " ", YW, " роках"], R).

dt_year_word(M, R) :-
    m_cap(M, 3, W), ( W == "рік" -> F = nom_m ; W == "року" -> F = gen ; W == "році" -> F = prep ; F = ins ),
    m_cap(M, 1, A), dt_num(M, 2, Y), ow(Y, F, YW), cat([A, YW, " ", W], R).

dt_year_suffix(M, R) :-
    m_cap(M, 3, S), ( S == "го" -> F = gen ; S == "му" -> F = dat ; S == "й" -> F = nom_m ; F = prep ),
    m_cap(M, 1, A), dt_num(M, 2, Y), ow(Y, F, YW), append(A, YW, R).

dt_year_abbr(M, R) :- dt_num(M, 1, Y), ow(Y, nom_m, YW), append(YW, " рік", R).

% ---------------------------------------------------------------------------

normalize_discourse_dates(T0, Out) :-
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ])((?:З|з|Із|із|Від|від))\\s+(\\d{4})\\s+(?:по|до)\\s+(\\d{4})\\s*(?:рр?\\.?|роки)?(?![\\dА-Яа-яЄєІіЇїҐґ])", T0, dd_span, T1),
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґ])((?:весна|літо|осінь|зима))\\s+(\\d{3,4})(?![\\dА-Яа-яЄєІіЇїҐґ])", [i], T1, dd_season, T2),
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґ])((?:на\\s+початку|у\\s+середині|в\\s+середині|наприкінці|у\\s+кінці|в\\s+кінці))\\s+(\\d{4})-х(?![А-Яа-яЄєІіЇїҐґ])", [i], T2, dd_decade, Out).

dd_span(M, R) :- m_cap(M, 1, A), m_cap(M, 2, P), dt_num(M, 3, Y1), dt_num(M, 4, Y2), ow(Y1, gen, W1), ow(Y2, gen, W2),
    cat([A, P, " ", W1, " до ", W2, " року"], R).
dd_season(M, R) :- m_cap(M, 1, A), m_cap(M, 2, S), dt_num(M, 3, Y), ow(Y, gen, W), cat([A, S, " ", W, " року"], R).
dd_decade(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, P), dt_num(M, 3, Y),
    ( Y =:= 2000 -> W = "двотисячних" ; ow(Y, pl, W) ), cat([A, P, " ", W], R).

% ---------------------------------------------------------------------------

normalize_biblical_references(T0, Out) :-
    Books = "(?:Ісая|Єзекіїл|Буття|Вихід|Левит|Числа|Повторення Закону|Псалми|Матвій|Марко|Лука|Іван)",
    append(["\\((", Books, ")\\s+([^)]{3,120})\\)"], P1), re_sub(P1, T0, bb_group, T1),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ])(", Books, ")\\s+(\\d{1,3}):(\\d{1,3})(?!\\d)"], P2), re_sub(P2, T1, bb_labelled, Out).

bb_group(M, R) :-
    m_cap(M, 1, B), m_cap(M, 2, Body),
    re_sub("(^|[^\\d])(\\d{1,3}):(\\d{1,3})(?!\\d)", Body, bb_cv, Body1),
    cat(["(", B, " ", Body1, ")"], R).
bb_cv(M, R) :- m_cap(M, 1, A), dt_num(M, 2, C), dt_num(M, 3, V), nw(C, CW), nw(V, VW), cat([A, "розділ ", CW, ", вірш ", VW], R).
bb_labelled(M, R) :- m_cap(M, 1, A), m_cap(M, 2, B), dt_num(M, 3, C), dt_num(M, 4, V), nw(C, CW), nw(V, VW),
    cat([A, B, " розділ ", CW, ", вірш ", VW], R).
