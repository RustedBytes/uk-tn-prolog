%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(units, [ normalize_time/3, normalize_fractions/2, normalize_percent/2,
                   normalize_measurements/2, normalize_medical/2, normalize_scientific/3,
                   normalize_math/2, normalize_decimals/2, normalize_overprecise_currency_decimals/2,
                   normalize_multipliers/3, normalize_versions/2, normalize_negatives/2,
                   normalize_text_with_numbers/2, temperature_unit_pattern/1, clock_words/5 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/lexicon').
:- use_module('../lib/patterns').
:- use_module('../lib/numbers').
:- use_module('../lib/readers').
:- use_module(context).
:- use_module(ordinals).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/units.rs: clock times, fractions, percent, measurements,
    medical notation, scientific notation, multipliers, versions, decimals,
    negatives and the final plain-number pass. */

un_num(M, I, N) :- m_cap(M, I, D), digits_value(D, N).

signed_number("(?:\\+|-|−|–|—)?(?:\\d+(?:[.,]\\d+)?|[.,]\\d+)").
not_letter("(?![A-Za-zА-Яа-яЄєІіЇїҐґ])").
range_prefix("(^|[\\s(\\[{:;,.!?=]|(?:[-–—]\\s+))").

% ---------------------------------------------------------------------------
% Clock times
% ---------------------------------------------------------------------------

%  clock_words(+H, +M, +S (none or N), +Locative, -Chars)
clock_words(H, Mi, S, Loc, Out) :-
    (   ( H =:= 0 ; H =:= 24 ), Mi =:= 0, ( S == none ; S =:= 0 ) -> Out = "опівночі"
    ;   ( Loc == true -> ow(H, loc_f, HW0), append(HW0, " годині", HW) ; hours_words(H, HW) ),
        ( Mi =\= 0 -> minutes_words(Mi, minute, MW), cat([HW, " ", MW], O1) ; O1 = HW ),
        ( S \== none, S =\= 0 -> minutes_words(S, second, SW), cat([O1, " ", SW], Out) ; Out = O1 )
    ).

%  "після 14:30", "до 18:00", "з 9:15": the hour in the genitive, "після чотирнадцятої
%  години тридцяти хвилин" (tn_core's gen_time, which the ITN reads back).
governed_by_gen(M) :-
    m_prefix(M, P), m_cap(M, 1, G1), append(P, G1, T), preceding_word(T, W),
    memberchk(W, ["з", "із", "зі", "до", "від", "після"]), !.
clock_words_gen(H, Mi, Out) :-
    ow(H, gen_f, HW0), append(HW0, " години", HW),
    (   Mi =:= 0 -> Out = HW
    ;   nw_case(Mi, f, gen, MW0), ( Mi mod 10 =:= 1, Mi mod 100 =\= 11 -> F = "хвилини" ; F = "хвилин" ),
        cat([HW, " ", MW0, " ", F], Out)
    ).

governed_by_o(M) :-
    m_prefix(M, P), m_cap(M, 1, G1), append(P, G1, T), preceding_word(T, W), ( W == "о" ; W == "об" ), !.

opt_sec(M, I, S) :- ( m_matched(M, I) -> un_num(M, I, S) ; S = none ).

normalize_time(Style, T0, Out) :-
    re_sub("(^|[^A-Za-z\\d:])(\\d+)\\s*:\\s*([A-Za-z])(?![A-Za-z\\d])", T0, tm_var_ratio, T1),
    re_sub_flags("(^|[^\\d:])(\\d{1,2}):([0-5]\\d)(?::([0-5]\\d))?\\s*(a\\.?m\\.?|p\\.?m\\.?)(?![A-Za-z])", [i], T1, tm_ampm, T2),
    re_sub_flags("(^|[^\\d:])(\\d{1,2}):([0-5]\\d)(?::([0-5]\\d))?\\s*(UTC|GMT)(?:\\s*([+-])\\s*(\\d{1,2})(?::?([0-5]\\d))?)?(?![A-Za-z\\d])", [i], T2, tm_zoned, T3),
    re_sub("(^|[^\\d:])(\\d{1,2}):([0-5]\\d)(?::([0-5]\\d))?\\s+([+-])(\\d{2}):([0-5]\\d)(?!\\d)", T3, tm_offset, T4),
    re_sub_flags("(^|[^\\d:])(\\d{1,2}):([0-5]\\d)(?::([0-5]\\d))?\\s+([A-Za-z_+-]+/[A-Za-z0-9_+/-]+)(?![A-Za-z0-9_+/-])", [i], T4, tm_iana, T5),
    re_sub("(^|[^\\d:])(\\d{1,2}):([0-5]\\d):([0-5]\\d)(?!\\d)(?!:\\d)", T5, tm_hms, T6),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ\\d])((?:О|о)(?:б)?) (\\d{1,2})(?:-|–|—)?(?:й|ій|а|ої)(?![А-Яа-яЄєІіЇїҐґ])", T6, tm_oclock, T7),
    re_sub_flags("(^|[^\\d:])(\\d{1,2}):([0-5]\\d)\\s+(ранку|дня|вечора|ночі)(?![А-Яа-яЄєІіЇїҐґ\\d:])", [i], T7, tm_day_period, T8),
    re_sub("(^|[^\\d:])(\\d{1,2}):([0-5]\\d)(?!\\d)(?!:\\d)", T8, tm_hm(Style), T9),
    re_sub("(^|[^\\d:])(\\d+):(\\d+)(?!\\d)(?!:\\d)", T9, tm_ratio(Style), Out).

tm_var_ratio(M, R) :-
    m_cap(M, 1, A), un_num(M, 2, N), m_cap(M, 3, L), nw(N, W), spell_identifier_letters(L, LW),
    cat([A, W, " до ", LW], R).

tm_ampm(M, R) :-
    un_num(M, 2, H),
    (   H >= 1, H =< 12
    ->  m_cap(M, 5, P0), lower(P0, P), ( P = [p|_] -> PM = true ; PM = false ),
        ( H =:= 12 -> ( PM == true -> CH = 12 ; CH = 0 ) ; CH = H ),
        (   PM == false, H =:= 12 -> Suf = []
        ;   PM == true, ( H < 6 ; H =:= 12 ) -> Suf = " дня"
        ;   PM == true -> Suf = " вечора"
        ;   H < 5 -> Suf = " ночі"
        ;   Suf = " ранку"
        ),
        opt_sec(M, 4, S), un_num(M, 3, Mi), ( governed_by_o(M) -> Loc = true ; Loc = false ),
        clock_words(CH, Mi, S, Loc, CW), m_cap(M, 1, A), cat([A, CW, Suf], R)
    ;   m_whole(M, R)
    ).

tm_zoned(M, R) :-
    un_num(M, 2, H),
    ( m_matched(M, 7) -> un_num(M, 7, Off) ; Off = 0 ),
    ( m_matched(M, 8) -> un_num(M, 8, OffM) ; OffM = 0 ),
    (   ( H > 23 ; Off > 14 ; Off =:= 14, OffM =\= 0 ) -> m_whole(M, R)
    ;   opt_sec(M, 4, S), un_num(M, 3, Mi), clock_words(H, Mi, S, false, CW), m_cap(M, 1, A),
        cat([A, CW, " за всесвітнім координованим часом"], R0),
        (   m_matched(M, 6)
        ->  m_cap(M, 6, Sg), ( Sg == "+" -> SW = "плюс " ; SW = "мінус " ), hours_words(Off, OW),
            ( OffM =\= 0 -> minutes_words(OffM, minute, MW), cat([" ", MW], MW1) ; MW1 = [] ),
            cat([R0, " ", SW, OW, MW1], R)
        ;   R = R0
        )
    ).

tm_offset(M, R) :-
    un_num(M, 2, H), un_num(M, 6, Off), un_num(M, 7, OffM),
    (   ( H > 23 ; Off > 14 ; Off =:= 14, OffM =\= 0 ) -> m_whole(M, R)
    ;   opt_sec(M, 4, S), un_num(M, 3, Mi), clock_words(H, Mi, S, false, CW), m_cap(M, 1, A),
        m_cap(M, 5, Sg), ( Sg == "+" -> SW = "плюс " ; SW = "мінус " ), hours_words(Off, OW),
        ( OffM =\= 0 -> minutes_words(OffM, minute, MW), cat([" ", MW], MW1) ; MW1 = [] ),
        cat([A, CW, " за часовим поясом ", SW, OW, MW1], R)
    ).

tm_iana(M, R) :-
    un_num(M, 2, H), m_cap(M, 5, Z0), lower(Z0, Z),
    (   H =< 23, zone_name(Z, ZN)
    ->  opt_sec(M, 4, S), un_num(M, 3, Mi), clock_words(H, Mi, S, false, CW), m_cap(M, 1, A),
        cat([A, CW, " ", ZN], R)
    ;   m_whole(M, R)
    ).
zone_name("europe/kyiv", "за київським часом").
zone_name("europe/london", "за лондонським часом").
zone_name("europe/warsaw", "за варшавським часом").
zone_name("america/new_york", "за нью-йоркським часом").
zone_name("america/los_angeles", "за лос-анджелеським часом").
zone_name("asia/tokyo", "за токійським часом").

tm_hms(M, R) :-
    un_num(M, 2, H),
    (   H > 23 -> m_whole(M, R)
    ;   un_num(M, 3, Mi), un_num(M, 4, S), ( governed_by_o(M) -> L = true ; L = false ),
        clock_words(H, Mi, S, L, CW), m_cap(M, 1, A), append(A, CW, R)
    ).

tm_oclock(M, R) :- m_cap(M, 1, A), m_cap(M, 2, P), un_num(M, 3, H), ow(H, nom_f, W), cat([A, P, " ", W, " година"], R).

tm_day_period(M, R) :-
    un_num(M, 2, H),
    (   H > 23 -> m_whole(M, R)
    ;   un_num(M, 3, Mi), ( governed_by_o(M) -> L = true ; L = false ), clock_words(H, Mi, none, L, CW),
        m_cap(M, 1, A), m_cap(M, 4, P), cat([A, CW, " ", P], R)
    ).

tm_hm(Style, M, R) :-
    (   Style == ratio -> m_whole(M, R)
    ;   un_num(M, 2, H), un_num(M, 3, Mi), m_cap(M, 1, A),
        (   H =:= 24, Mi =:= 0 -> clock_words(H, 0, none, false, CW), append(A, CW, R)
        ;   H > 23 -> m_whole(M, R)
        ;   governed_by_gen(M), H >= 1 -> clock_words_gen(H, Mi, CW), append(A, CW, R)
        ;   ( governed_by_o(M) -> L = true ; L = false ), clock_words(H, Mi, none, L, CW), append(A, CW, R)
        )
    ).

tm_ratio(Style, M, R) :-
    un_num(M, 2, L), un_num(M, 3, Ri), m_cap(M, 1, A),
    (   Style == clock
    ->  ( L =< 23, Ri =< 59 -> clock_words(L, Ri, none, false, CW), append(A, CW, R) ; m_whole(M, R) )
    ;   nw(L, LW), nw_case(Ri, m, gen, RW), cat([A, LW, " до ", RW], R)
    ).

% ---------------------------------------------------------------------------
% Fractions
% ---------------------------------------------------------------------------

vulgar("½", 1, 2). vulgar("⅓", 1, 3). vulgar("⅔", 2, 3). vulgar("¼", 1, 4). vulgar("¾", 3, 4).
vulgar("⅕", 1, 5). vulgar("⅖", 2, 5). vulgar("⅗", 3, 5). vulgar("⅘", 4, 5). vulgar("⅙", 1, 6).
vulgar("⅚", 5, 6). vulgar("⅐", 1, 7). vulgar("⅛", 1, 8). vulgar("⅜", 3, 8). vulgar("⅝", 5, 8).
vulgar("⅞", 7, 8). vulgar("⅑", 1, 9). vulgar("⅒", 1, 10).

normalize_fractions(T0, Out) :-
    findall(S-N-D, vulgar(S, N, D), Vs),
    foldl(vulgar_pass, Vs, T0, T1),
    unit_alt(U), not_letter(NL),
    append(["(^|[^\\d.,/])([+\\-]?)(\\d+)/(\\d+)\\s*(", U, ")", NL], P1),
    re_sub(P1, T1, fr_measured, T2),
    re_sub("(^|[^\\d.,/])([+\\-−]?)(\\d+) (\\d+)/(\\d+)\\b", T2, fr_mixed, T3),
    re_sub("(^|[^\\d.,/])([+\\-−]?)(\\d+)/(\\d+)\\b", T3, fr_plain, Out).

vulgar_pass(S-N-D, T0, Out) :-
    (   contains(T0, S)
    ->  unit_alt(U), not_letter(NL), say_fraction(N, D, F),
        append(["(\\d+)\\s*", S, "\\s*(", U, ")", NL], P1), re_sub(P1, T0, fr_v_mixed_unit(F), T1),
        append(["(^|[^\\d])", S, "\\s*(", U, ")", NL], P2), re_sub(P2, T1, fr_v_unit(F), T2),
        append(["(\\d+)\\s*", S], P3), re_sub(P3, T2, fr_v_mixed(F), T3),
        append(" ", F, SF), replace_all(S, SF, T3, Out)
    ;   Out = T0
    ).

fr_v_mixed_unit(F, M, R) :-
    m_cap(M, 2, U), atom_chars(K, U),
    (   unit(K, _, _, _, Dec, _) -> un_num(M, 1, N), nw_g(N, f, W), cat([W, " цілих і ", F, " ", Dec], R)
    ;   m_whole(M, R)
    ).
fr_v_unit(F, M, R) :-
    m_cap(M, 2, U), atom_chars(K, U),
    (   unit(K, _, _, _, Dec, _) -> m_cap(M, 1, A), cat([A, F, " ", Dec], R) ; m_whole(M, R) ).
fr_v_mixed(F, M, R) :- un_num(M, 1, N), nw_g(N, f, W), cat([W, " цілих і ", F], R).

spoken_sign(S, W) :- ( ( S == "-" ; S == "−" ) -> W = "мінус " ; S == "+" -> W = "плюс " ; W = [] ).

fr_measured(M, R) :-
    un_num(M, 3, N), un_num(M, 4, D), m_cap(M, 5, U), atom_chars(K, U),
    (   D =\= 0, unit(K, _, _, _, Dec, _)
    ->  m_cap(M, 1, A), m_cap(M, 2, S), spoken_sign(S, SW), say_fraction(N, D, F), cat([A, SW, F, " ", Dec], R)
    ;   m_whole(M, R)
    ).
fr_mixed(M, R) :-
    un_num(M, 3, Wh), un_num(M, 4, N), un_num(M, 5, D),
    (   D =\= 0 -> m_cap(M, 1, A), m_cap(M, 2, S), spoken_sign(S, SW), nw_g(Wh, f, WW), say_fraction(N, D, F),
        cat([A, SW, WW, " і ", F], R)
    ;   m_whole(M, R)
    ).
fr_plain(M, R) :-
    un_num(M, 3, N), un_num(M, 4, D),
    (   D =\= 0 -> m_cap(M, 1, A), m_cap(M, 2, S), spoken_sign(S, SW), say_fraction(N, D, F), cat([A, SW, F], R)
    ;   m_whole(M, R)
    ).

% ---------------------------------------------------------------------------
% Percent
% ---------------------------------------------------------------------------

has_dec(T) :- ( memberchk(('.'), T) ; memberchk((','), T) ), !.

normalize_percent(T0, Out) :-
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ-])(Близько|близько|Після|після|Менше|менше|Більше|більше|Без|без|Від|від|До|до|Із|із)\\s+([+\\-]?\\d+(?:[.,]\\d+)?)\\s*%", T0, pc_governed, T1),
    re_sub("([+\\-])(\\d+(?:[.,]\\d+)?)\\s*%", T1, pc_adjacent, T2),
    re_sub("(^|[^\\d.,+\\-])([+\\-]?\\d+(?:[.,]\\d+)?)\\s*%", T2, pc_plain, Out).

pc_governed(M, R) :-
    m_cap(M, 3, T),
    (   signed_number_words(T, gen, m, W)
    ->  ( has_dec(T) -> U = "відсотка" ; U = "відсотків" ), m_cap(M, 1, A), m_cap(M, 2, P),
        cat([A, P, " ", W, " ", U], R)
    ;   m_whole(M, R)
    ).
pc_adjacent(M, R) :-
    m_cap(M, 1, S), m_cap(M, 2, T), append(S, T, ST),
    (   signed_number_words(ST, nom, m, W)
    ->  (   has_dec(T) -> cat([" ", W, " відсотка"], R)
        ;   digits_value(T, V) -> plural_form(V, "відсоток", "відсотки", "відсотків", F), cat([" ", W, " ", F], R)
        ;   m_whole(M, R)
        )
    ;   m_whole(M, R)
    ).
pc_plain(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, Num),
    (   signed_number_words(Num, nom, m, W)
    ->  take_sign(Num, _, U),
        (   has_dec(Num) -> cat([A, W, " відсотка"], R)
        ;   digits_value(U, V) -> plural_form(V, "відсоток", "відсотки", "відсотків", F), cat([A, W, " ", F], R)
        ;   m_whole(M, R)
        )
    ;   take_sign(Num, SW, U),
        ( \+ has_dec(U) -> dbd(U, D), cat([A, SW, D, " відсотків"], R) ; m_whole(M, R) )
    ).

% ---------------------------------------------------------------------------
% Measurements
% ---------------------------------------------------------------------------

atomic_unit_alt(P) :-
    findall(K, ( unit(A, _, _, _, _, _), atom_chars(A, K),
                 \+ memberchk(('/'), K), \+ memberchk(('-'), K), \+ memberchk(' ', K), \+ memberchk('·', K) ), Ks),
    regex_alternation(Ks, P).

:- dynamic(units_memo/2).
um(Key, Goal, V) :- ( units_memo(Key, V0) -> V = V0 ; call(Goal, V0), assertz(units_memo(Key, V0)), V = V0 ).

atom_pattern(P) :- um(atom_pattern, mk_atom_pattern, P).
mk_atom_pattern(P) :- atomic_unit_alt(A), append(["(?:", A, ")(?:²|³|2|3)?"], P).

unit_of(Cs, K, G) :- atom_chars(K, Cs), unit(K, _, _, _, _, G), !.

normalize_measurements(T0, Out) :-
    signed_number(N), unit_alt(U), not_letter(NL), atom_pattern(AP),
    um(ms_tol, mk_tol, P1), re_sub(P1, T0, ms_tolerance, T1),
    um(ms_paren, mk_paren, P2), re_sub(P2, T1, ms_paren_denominator, T2),
    um(ms_formula, mk_formula, P3), re_sub(P3, T2, ms_formula(AP), T3),
    pattern(measurements, P4), re_sub(P4, T3, ms_plain, Out),
    _ = N-U-NL.

mk_tol(P) :- signed_number(N), unit_alt(U), not_letter(NL),
    append(["(^|[^\\d.,])(", N, ")\\s*±\\s*(", N, ")\\s*(", U, ")", NL], P).
mk_paren(P) :- signed_number(N), atom_pattern(A), not_letter(NL),
    append(["(^|[^\\d.,])(", N, ")\\s*(", A, ")\\s*/\\s*\\(\\s*(", A, ")\\s*(?:·|\\*)\\s*(", A, ")\\s*\\)", NL], P).
mk_formula(P) :- atom_pattern(A), not_letter(NL),
    append(["(^|[^\\d.,])([+\\-−]?\\d+(?:[.,]\\d+)?)\\s*(", A, "\\s*(?:·|\\*|/)\\s*", A,
            "(?:\\s*(?:·|\\*|/)\\s*", A, ")*)(?!\\s*/)", NL], P).

ms_tolerance(M, R) :-
    m_cap(M, 4, U),
    (   unit_of(U, K, G)
    ->  ( G == f -> GG = f ; GG = m ), m_cap(M, 2, B), m_cap(M, 3, Q),
        (   signed_number_words(B, nom, GG, BW) -> read_measurement_quantity(Q, K, QW), m_cap(M, 1, A),
            cat([A, BW, " плюс мінус ", QW], R)
        ;   m_whole(M, R)
        )
    ;   m_whole(M, R)
    ).

ms_paren_denominator(M, R) :-
    m_cap(M, 3, U1), m_cap(M, 4, U2), m_cap(M, 5, U3),
    (   unit_of(U1, K1, _), unit_of(U2, K2, _), unit_of(U3, K3, _)
    ->  m_cap(M, 2, Q), read_measurement_quantity(Q, K1, QW), unit(K2, O2, _, _, _, _), unit(K3, O3, _, _, _, _),
        m_cap(M, 1, A), cat([A, QW, " поділити на ", O2, " помножити на ", O3], R)
    ;   m_whole(M, R)
    ).

ms_formula(AP, M, R) :-
    m_cap(M, 3, E), m_cap(M, 2, Q), m_cap(M, 1, A),
    (   unit_of(E, K, _) -> read_measurement_quantity(Q, K, W), append(A, W, R)
    ;   re_find_all(AP, E, Ms), Ms \== [],
        formula_factors(Ms, Q, true, false, Parts)
    ->  append(A, Parts, R)
    ;   m_whole(M, R)
    ).

formula_factors([], _, _, _, []).
formula_factors([F|Fs], Q, First, Den0, Out) :-
    m_prefix(F, Sep), m_whole(F, Tok),
    ( memberchk(('/'), Sep) -> Div = true ; Div = false ),
    ( ( Den0 == true ; Div == true ) -> Den = true ; Den = false ),
    factor_words(Tok, Q, First, Den, W),
    (   First == true -> Conn = []
    ;   Den == true, Div == true -> Conn = " поділити на "
    ;   Conn = " помножити на "
    ),
    append(Conn, W, Part),
    formula_factors(Fs, Q, false, Den, Rest),
    append(Part, Rest, Out).

factor_words(Factor, Q, First, Den, Out) :-
    (   unit_of(Factor, K, _) -> Exp = []
    ;   member(S-E, ["²"-" у квадраті", "³"-" у кубі", "2"-" у квадраті", "3"-" у кубі"]),
        append(Base, S, Factor) -> unit_of(Base, K, _), Exp = E
    ),
    (   First == true -> read_measurement_quantity(Q, K, W), append(W, Exp, Out)
    ;   unit(K, One, _, _, _, _),
        ( Den == true, accusative(One, Acc) -> Name = Acc ; Name = One ),
        append(Name, Exp, Out)
    ).

accusative("секунда", "секунду"). accusative("хвилина", "хвилину"). accusative("година", "годину").
accusative("миля", "милю"). accusative("тонна", "тонну"). accusative("унція", "унцію").
accusative("атмосфера", "атмосферу").

ms_plain(M, R) :-
    m_cap(M, 3, U),
    (   unit_of(U, K, _) -> m_cap(M, 1, A), m_cap(M, 2, Q), m_cap(M, 4, D), read_measurement_quantity(Q, K, W), cat([A, W, D], R)
    ;   m_whole(M, R)
    ).

% ---------------------------------------------------------------------------
% Medical notation and temperature
% ---------------------------------------------------------------------------

temperature_unit_pattern(P) :- um(temp_unit, mk_temp_unit, P).
mk_temp_unit(P) :-
    DegreeSymbol = "(?:°\\s*(?:Celsius|celsius|Fahrenheit|fahrenheit|C|c|С|с|F|f|N|n|D(?:e|E)|d[eE]|R(?:a|A|e|E|é|É|ø|Ø|ō|Ō)?|r(?:a|e|é|ø|ō)?)|℃|℉)",
    KelvinSymbol = "(?:K|\\u{041a}|\\u{212a}|°\\s*(?:K|k|\\u{041a}|\\u{043a}))",
    Degrees = "(?:град\\.?|Град\\.?|ГРАД\\.?|градус(?:а|и|ів)?|Градус(?:а|и|ів)?|ГРАДУС(?:А|И|ІВ)?)",
    DegreeScale = "(?:C|c|С|с|F|f|R|r|Ra|ra|Re|re|Ré|ré|De|de|Rø|rø|Rō|rō|Цельсія|цельсія|ЦЕЛЬСІЯ|Фаренгейта|фаренгейта|ФАРЕНГЕЙТА|Ранкіна|ранкіна|РАНКІНА|Реомюра|реомюра|РЕОМЮРА|Деліля|деліля|ДЕЛІЛЯ|Ньютона|ньютона|НЬЮТОНА|Ремера|ремера|РЕМЕРА|за\\s+(?:Цельсієм|цельсієм|ЦЕЛЬСІЄМ|Фаренгейтом|фаренгейтом|ФАРЕНГЕЙТОМ|Ранкіном|ранкіном|РАНКІНОМ|Реомюром|реомюром|РЕОМЮРОМ|Делілем|делілем|ДЕЛІЛЕМ|Ньютоном|ньютоном|НЬЮТОНОМ|Ремером|ремером|РЕМЕРОМ))",
    KelvinName = "(?:кельвін(?:а|и|ів)?|Кельвін(?:а|и|ів)?|КЕЛЬВІН(?:А|И|ІВ)?)",
    KelvinDegreeName = "(?:K|k|\\u{041a}|\\u{043a}|\\u{212a}|Кельвіна|кельвіна|КЕЛЬВІНА|за\\s+(?:Кельвіном|кельвіном|КЕЛЬВІНОМ))",
    append(["(?:", DegreeSymbol, "|(?:C|c|С|с|F|f)(?!\\.)|", KelvinName, "|", KelvinSymbol, "|", Degrees,
            "\\s+(?:", DegreeScale, "|", KelvinDegreeName, "))"], P).

normalize_medical(T0, Out) :-
    re_sub_flags("(^|[^\\d.,])(\\d+(?:[.,]\\d+)?)\\s*(мг|мл|г)\\s*/\\s*(мл|л)(?![A-Za-zА-Яа-яЄєІіЇїҐґ])", [i], T0, md_concentration, T1),
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґ\\d])(тиск\\s+)(\\d{2,3})\\s*/\\s*(\\d{2,3})\\s*мм\\s*рт\\.?\\s*ст\\.?", [i], T1, md_labelled_pressure, T2),
    re_sub_flags("(^|[^\\d.,])(\\d{2,3})\\s*/\\s*(\\d{2,3})\\s*мм\\s*рт\\.?\\s*ст\\.?", [i], T2, md_pressure, T3),
    um(md_temp_tol, mk_temp_tol, P4), re_sub(P4, T3, md_temp_tolerance, T4),
    um(md_gov_temp, mk_gov_temp, P5), re_sub(P5, T4, md_governed_temp, T5),
    um(md_temp, mk_temp, P6), re_sub(P6, T5, md_temperature, T6),
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґ\\d])(\\d+)\\s*(?:р\\.|раз(?:и|ів)?)(\\s+на\\s+(?:день|добу|тиждень|місяць))(?![А-Яа-яЄєІіЇїҐґ])", [i], T6, md_frequency, T7),
    re_sub("(^|[^А-Яа-яЄєІіЇїҐґ\\d])№\\s*(\\d{1,4})(?![\\d/])", T7, md_number_sign, Out).

mk_temp_tol(P) :- range_prefix(RP), signed_number(N), temperature_unit_pattern(TU), not_letter(NL),
    append([RP, "(", N, ")\\s*±\\s*(", N, ")\\s*(", TU, ")", NL], P).
mk_gov_temp(P) :- signed_number(N), temperature_unit_pattern(TU), not_letter(NL),
    append(["(^|[^А-Яа-яЄєІіЇїҐґ-])(Близько|близько|Після|після|Менше|менше|Більше|більше|Без|без|Від|від|До|до|Із|із)\\s+(",
            N, ")\\s*(", TU, ")", NL], P).
mk_temp(P) :- range_prefix(RP), signed_number(N), temperature_unit_pattern(TU), not_letter(NL),
    append([RP, "(", N, ")\\s*(", TU, ")", NL], P).

md_concentration(M, R) :-
    m_cap(M, 3, F0), m_cap(M, 4, T0), lower(F0, F), lower(T0, T),
    (   unit_of(F, KF, _), unit_of(T, KT, _)
    ->  m_cap(M, 2, Q), read_measurement_quantity(Q, KF, QW), unit(KT, One, _, _, _, _), m_cap(M, 1, A),
        cat([A, QW, " на ", One], R)
    ;   m_whole(M, R)
    ).
md_labelled_pressure(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, L), un_num(M, 3, X), un_num(M, 4, Y), nw(X, XW), nw(Y, YW),
    cat([A, L, XW, " на ", YW, " міліметрів ртутного стовпа"], R).
md_pressure(M, R) :-
    m_cap(M, 1, A), un_num(M, 2, X), un_num(M, 3, Y), nw(X, XW), nw(Y, YW),
    cat([A, XW, " на ", YW, " міліметрів ртутного стовпа"], R).
md_temp_tolerance(M, R) :-
    m_cap(M, 4, S),
    (   temperature_scale(S, K), m_cap(M, 2, B), m_cap(M, 3, T),
        signed_number_words(B, nom, m, BW), temperature_quantity_words(T, K, nom, TW)
    ->  m_cap(M, 1, A), cat([A, BW, " плюс мінус ", TW], R)
    ;   m_whole(M, R)
    ).
md_governed_temp(M, R) :-
    m_cap(M, 4, S),
    (   temperature_scale(S, K), m_cap(M, 3, T), temperature_quantity_words(T, K, gen, W)
    ->  m_cap(M, 1, A), m_cap(M, 2, P), cat([A, P, " ", W], R)
    ;   m_whole(M, R)
    ).
md_temperature(M, R) :-
    m_cap(M, 3, S),
    (   temperature_scale(S, K), m_cap(M, 2, T), temperature_quantity_words(T, K, nom, W)
    ->  m_cap(M, 1, A), append(A, W, R)
    ;   m_whole(M, R)
    ).
md_frequency(M, R) :-
    m_cap(M, 1, A), un_num(M, 2, N), m_cap(M, 3, Rest), nw(N, W), plural_form(N, "раз", "рази", "разів", F),
    cat([A, W, " ", F, Rest], R).
md_number_sign(M, R) :- m_cap(M, 1, A), un_num(M, 2, N), nw(N, W), cat([A, "номер ", W], R).

% ---------------------------------------------------------------------------
% Scientific notation
% ---------------------------------------------------------------------------

lower_superscripts(T, Out) :- ls(T, false, [], Out).
ls([], _, _, []).
ls([C|Cs], InExp, Prev, Out) :-
    (   superscript(C, P)
    ->  (   InExp == true -> Out = [P|Out1], ls(Cs, true, P, Out1)
        ;   Prev \== [], digit(Prev) -> Out = [('^'), P|Out1], ls(Cs, true, P, Out1)
        ;   Out = [C|Out1], ls(Cs, false, C, Out1)
        )
    ;   Out = [C|Out1], ls(Cs, false, C, Out1)
    ).
superscript('\x2070\', '0'). superscript('\xb9\', '1'). superscript('\xb2\', '2'). superscript('\xb3\', '3').
superscript('\x2074\', '4'). superscript('\x2075\', '5'). superscript('\x2076\', '6'). superscript('\x2077\', '7').
superscript('\x2078\', '8'). superscript('\x2079\', '9'). superscript('\x207b\', '-'). superscript('\x207a\', '+').

exponent_words(T0, Out) :-
    ( T0 = ['−'|T1] -> true ; T1 = T0 ),
    (   T1 = ['-'|T] -> S = "мінус " ; T1 = ['+'|T] -> S = "плюс " ; T = T1, S = [] ),
    digits_value(T, V), nw(V, W), append(S, W, Out).
exponent_token(['−'|R], ['-'|R]) :- !.
exponent_token(T, T).

scientific_words(Base, Exp, Out) :-
    signed_number_words(Base, nom, m, BW), exponent_token(Exp, E1), exponent_words(E1, EW),
    cat([BW, " помножити на десять у степені ", EW], Out).

scientific_unit(_, [], []) :- !.
scientific_unit(Q0, U, Out) :-
    (   unit_of(U, K, _)
    ->  unit(K, One, Few, Many, Dec, _),
        ( Q0 = [S|Q], memberchk(S, "+-") -> true ; Q = Q0 ),
        (   has_dec(Q) -> append(" ", Dec, Out)
        ;   digits_value(Q, V) -> plural_form(V, One, Few, Many, F), append(" ", F, Out)
        ;   Out = []
        )
    ;   Out = []
    ).

normalize_scientific(Style, T0, Out) :-
    lower_superscripts(T0, T1),
    unit_alt(U),
    append(["(?:\\s*(", U, "))?(?![A-Za-zА-Яа-яЄєІіЇїҐґ])"], UnitSuffix),
    append(["(?:\\s*(", U, "))?"], OptUnit),
    re_sub("(^|[^\\d])([+-]?\\d+(?:[.,]\\d+)?)\\s*(?:×|·|x|X|\\*)\\s*10−(\\d+)\\s*°[CС](?:−|-)(\\d+)(?!\\d)", T1, sc_inverse_celsius, T2),
    append(["(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ\\d.,])([+-]?\\d+(?:[.,]\\d+)?)\\s*(?:×|·|x|X|\\*)\\s*10\\s*\\^\\s*([+-]?\\d+)(?!\\d)", UnitSuffix], P3),
    re_sub(P3, T2, sc_times_ten, T3),
    append(["(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ\\d.,])([+-]?\\d+(?:[.,]\\d+)?)\\s*(?:×|·|x|X|\\*)\\s*10\\s*((?:\\+|-|−)\\d+)(?!\\d)", OptUnit], P4),
    re_sub(P4, T3, sc_times_ten, T4),
    re_sub("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ\\d.,])([+-]?\\d+(?:[.,]\\d+)?)[eE]([+-]?\\d+)(?![A-Za-zА-Яа-яЄєІіЇїҐґ\\d])", T4, sc_e, T5),
    append(["(^|[^\\d])10−(\\d+)\\s*(?:-|–|—)\\s*10−(\\d+)(?:\\s*(секунди|секунда|секунд|", U, "))?(?![A-Za-zА-Яа-яЄєІіЇїҐґ])"], P6),
    re_sub(P6, T5, sc_neg_range(Style), T6),
    append(["(^|[^\\d])10−(\\d+)(?!\\d)", OptUnit], P7),
    re_sub(P7, T6, sc_neg_power, T7),
    re_sub("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ\\d.,])([+-]?\\d+(?:[.,]\\d+)?)\\s*\\^\\s*([+-]?\\d+)(?!\\d)", T7, sc_power, Out).

sc_inverse_celsius(M, R) :-
    m_cap(M, 2, B), m_cap(M, 3, E),
    (   scientific_words(B, ['-'|E], W)
    ->  un_num(M, 4, I), ( I =:= 1 -> P = [] ; nw(I, IW), append(" у степені ", IW, P) ),
        m_cap(M, 1, A), cat([A, W, " на градус Цельсія", P], R)
    ;   m_whole(M, R)
    ).
sc_times_ten(M, R) :-
    m_cap(M, 2, B), m_cap(M, 3, E),
    (   scientific_words(B, E, W) -> m_cap(M, 4, U), scientific_unit(B, U, UW), m_cap(M, 1, A), cat([A, W, UW], R)
    ;   m_whole(M, R)
    ).
sc_e(M, R) :-
    m_cap(M, 2, B), m_cap(M, 3, E),
    ( scientific_words(B, E, W) -> m_cap(M, 1, A), append(A, W, R) ; m_whole(M, R) ).
sc_neg_range(Style, M, R) :-
    m_cap(M, 2, L), m_cap(M, 3, H),
    (   exponent_words(['-'|L], LW), exponent_words(['-'|H], HW)
    ->  (   m_matched(M, 4) -> m_cap(M, 4, U),
            ( memberchk(U, ["секунди", "секунда", "секунд"]) -> UW = " секунд" ; scientific_unit("10", U, UW) )
        ;   UW = []
        ),
        append("десяти у степені ", LW, LL), append("десяти у степені ", HW, HH),
        range_connector(Style, LL, HH, false, C), m_cap(M, 1, A), cat([A, C, UW], R)
    ;   m_whole(M, R)
    ).
sc_neg_power(M, R) :-
    m_cap(M, 2, E),
    (   exponent_words(['-'|E], EW) -> m_cap(M, 3, U), scientific_unit("10", U, UW), m_cap(M, 1, A),
        cat([A, "десять у степені ", EW, UW], R)
    ;   m_whole(M, R)
    ).
sc_power(M, R) :-
    m_cap(M, 2, B), m_cap(M, 3, E),
    (   signed_number_words(B, nom, m, BW), exponent_words(E, EW) -> m_cap(M, 1, A), cat([A, BW, " у степені ", EW], R)
    ;   m_whole(M, R)
    ).

% ---------------------------------------------------------------------------
% Math, decimals, multipliers, versions, negatives, plain numbers
% ---------------------------------------------------------------------------

normalize_math(T0, Out) :- re_sub("(\\d)\\s*\\+\\s*(?=\\d)", T0, mt_plus, Out).
mt_plus(M, R) :- m_cap(M, 1, D), append(D, " плюс ", R).

normalize_decimals(T0, Out) :- re_sub("\\b(\\d+)[,.](\\d+)\\b", T0, dc_dec, Out).
dc_dec(M, R) :- m_cap(M, 1, I), m_cap(M, 2, F), decimal_words_or_digits(I, F, R).

normalize_overprecise_currency_decimals(T0, Out) :-
    re_sub_flags("\\b(\\d+),(\\d{3,})(?=\\s*(?:грн|UAH|USD|EUR|GBP|[$€£₴]|долар|євро|фунт))", [i], T0, oc_dec, Out).
oc_dec(M, R) :- m_cap(M, 1, I), m_cap(M, 2, F), nw_digits(I, IW), dbd(F, FW), cat([IW, " кома ", FW], R).

multiplier("тис", "тисяча", "тисячі", "тисяч", "тисячі", true).
multiplier("млн", "мільйон", "мільйони", "мільйонів", "мільйона", false).
multiplier("млрд", "мільярд", "мільярди", "мільярдів", "мільярда", false).
multiplier("трлн", "трильйон", "трильйони", "трильйонів", "трильйона", false).

normalize_multipliers(GovernedOnly, T0, Out) :-
    re_sub_flags("(^|[^А-Яа-яЄєІіЇїҐґ-])(Близько|близько|Після|після|Менше|менше|Більше|більше|Серед|серед|Без|без|Від|від|До|до|Із|із)\\s+(\\d+(?:[.,]\\d+)?)\\s*(тис|млн|млрд|трлн)\\.?(?![а-яіїєґ])", [i], T0, mu_governed, T1),
    (   GovernedOnly == true -> Out = T1
    ;   re_sub_flags("\\b(\\d+(?:[.,]\\d+)?)\\s*(тис|млн|млрд|трлн)(\\.?)(?![а-яіїєґ])", [i], T1, mu_plain, Out)
    ).

mu_governed(M, R) :-
    m_cap(M, 4, K0), lower(K0, K),
    (   multiplier(K, _, _, Many, Dec, Fem), m_cap(M, 3, N),
        ( Fem == true -> G = f ; G = m ), signed_number_words(N, gen, G, W)
    ->  ( has_dec(N) -> U = Dec ; U = Many ), m_cap(M, 1, A), m_cap(M, 2, P), cat([A, P, " ", W, " ", U], R)
    ;   m_whole(M, R)
    ).
mu_plain(M, R) :-
    m_cap(M, 2, K0), lower(K0, K),
    (   multiplier(K, One, Few, Many, Dec, Fem)
    ->  ( m_matched(M, 3), m_suffix(M, []) -> m_cap(M, 3, Period) ; Period = [] ),
        m_cap(M, 1, Num),
        (   split_decimal(Num, I, F)
        ->  ( decimal_words(I, F, W) -> cat([W, " ", Dec, Period], R) ; m_whole(M, R) )
        ;   digits_value(Num, N) -> ( Fem == true -> nw_g(N, f, W) ; nw(N, W) ), plural_form(N, One, Few, Many, Fm), cat([W, " ", Fm, Period], R)
        ;   dbd(Num, W), cat([W, " ", Many, Period], R)
        )
    ;   m_whole(M, R)
    ).

normalize_versions(T0, Out) :-
    re_sub("(^|[\\s(\\[{:,;])((?:(?:В|в)ерсі(?:я|ї|ю|єю)|(?:Р|р)еліз(?:у|ом)?|(?:В|в)ипуск(?:у|ом)?|(?:П|п)ункт(?:у|ом|і|а)?|(?:Р|р)озділ(?:у|ом|і|а)?)\\s+)(\\d+(?:\\.\\d+)+)\\b", T0, vr_named, T1),
    re_sub("\\b([A-Za-z][A-Za-z0-9_\\-]*\\s+)(\\d+(?:\\.\\d+)+)\\b", T1, vr_after_word, T2),
    re_sub("\\b([vV])(\\d+(?:\\.\\d+)+)\\b", T2, vr_v, T3),
    re_sub("\\b([A-Za-z])\\.(\\d{1,6})\\b", T3, vr_letter_dot, T4),
    re_sub("\\b(\\d+)\\.(\\d+)([A-Za-z]{1,6})\\b", T4, vr_num_suffix, T5),
    re_sub("\\b\\d+(?:\\.\\d+){2,}\\b", T5, vr_dotted, Out).

vr_named(M, R) :- m_cap(M, 1, A), m_cap(M, 2, B), m_cap(M, 3, V), read_dotted(V, W), cat([A, B, W], R).
vr_after_word(M, R) :- m_cap(M, 1, A), m_cap(M, 2, V), read_dotted(V, W), append(A, W, R).
vr_v(M, R) :- m_cap(M, 1, L), m_cap(M, 2, V), spell_identifier_letters(L, LW), read_dotted(V, W), cat([LW, " ", W], R).
vr_letter_dot(M, R) :- m_cap(M, 1, L), m_cap(M, 2, D), spell_identifier_letters(L, LW), nw_digits(D, DW), cat([LW, " крапка ", DW], R).
vr_num_suffix(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, B), m_cap(M, 3, L), nw_digits(A, AW), nw_digits(B, BW), spell_identifier_letters(L, LW),
    cat([AW, " крапка ", BW, " ", LW], R).
vr_dotted(M, R) :- m_whole(M, V), read_dotted(V, R).

normalize_negatives(T0, Out) :- re_sub("(^|[\\s(\\[])(?:-|−|–|—)(\\d)", T0, ng_minus, Out).
ng_minus(M, R) :- m_cap(M, 1, A), m_cap(M, 2, D), cat([A, "мінус ", D], R).

normalize_text_with_numbers(T0, Out) :- re_sub("\\b\\d+\\b", T0, tn_number, Out).
tn_number(M, R) :- m_whole(M, D), ( D = ['0', _|_] -> dbd(D, R) ; nw_digits(D, R) ).
