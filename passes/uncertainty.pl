%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(uncertainty, [ flag_uncertain/3 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/lexicon').
:- use_module('../lib/patterns').
:- use_module(structural).
:- use_module(dates).
:- use_module(protect).
:- use_module(alphanumeric).
:- use_module(asr).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of uncertainty.rs: report every place where normalization involved a
    judgement call. flag_uncertain(+Options, +Text, -Spans), Options = none for
    flag_uncertain() or an option list for flag_uncertain_with().
    Each span is span(Start, Stop, Text, Reason, Category, Severity) with
    UTF-8 byte offsets, sorted by (Start, Stop). */

fu_num(M, I, N) :- m_cap(M, I, D), digits_value(D, N).

%  Collector: list of span(S, E, Reason, Cat, Sev) in insertion order (char offsets).
add(S, E, R, C, V, Acc0, Acc) :- ( memberchk(span(S, E, _, _, _), Acc0) -> Acc = Acc0 ; append(Acc0, [span(S, E, R, C, V)], Acc) ).
seen(S, E, Acc) :- memberchk(span(S, E, _, _, _), Acc).

each(P, Flags, T, Goal, A0, A) :- re_find_all_flags(P, Flags, T, Ms), foldl(Goal, Ms, A0, A).

unresolved(none, _, _) :- !.
unresolved(Opts, K, V) :- opt(Opts, K, V).

flag_uncertain(Opts, T, Spans) :-
    A0 = [],
    ( unresolved(Opts, numeric_date_order, preserve_ambiguous)
    -> each("\\b(?:0?[1-9]|1[0-2])[./-](?:0?[1-9]|1[0-2])[./-](?:\\d{2}|\\d{4})\\b", [], T, fu_whole("ambiguous numeric date order (day/month or month/day)", date, warning), A0, A1)
    ; A1 = A0 ),
    ( unresolved(Opts, colon_style, contextual)
    -> each("(^|[^\\d:])(\\d{1,2}):([0-5]\\d)(?![\\d:])", [], T, fu_colon, A1, A2) ; A2 = A1 ),
    ( unresolved(Opts, currency_symbol_policy, preserve_ambiguous)
    -> each("(?:\\$|¥)\\s*\\d+(?:[.,]\\d+)?", [], T, fu_whole("ambiguous currency symbol (currency depends on locale)", currency, warning), A2, A3) ; A3 = A2 ),
    each("(^|[^\\d])(\\d{1,2})\\.(\\d{1,2})\\.(\\d{3,4})(?![\\d])", [], T, fu_numeric_date, A3, A4),
    each("(^|[^\\d])(\\d{4})-(\\d{1,2})(?:-(\\d{1,2}))?(?!\\d)", [], T, fu_iso_date, A4, A5),
    each("\\b(\\d{4})-W(\\d{2})(?:-(\\d))?\\b", [i], T, fu_iso_week, A5, A6),
    each("\\b(\\d{4})-(\\d{3})\\b", [], T, fu_iso_ordinal, A6, A7),
    each("(?:UTC|GMT)\\s*([+-])(\\d{2}):?(\\d{2})(?!\\d)", [i], T, fu_tz, A7, A8),
    each("(^|[\\s(])([+-])(\\d{2}):(\\d{2})(?!\\d)", [], T, fu_bare_tz, A8, A9),
    each("(\\b\\d{1,2}:[0-5]\\d(?::[0-5]\\d)?\\s+)([A-Za-z_+-]+/[A-Za-z0-9_+/-]+)\\b", [], T, fu_iana, A9, A10),
    each("(^|[^\\d.,])(\\d{1,3},\\d{3})(?![\\d])", [], T, fu_group(2, "single comma group (decimal or thousands separator?)", ambiguous_number_grouping, warning), A10, A11),
    each("(^|[^\\d:])(\\d{1,3}):(\\d{2})(?::(\\d{2}))?(?![\\d:])", [], T, fu_invalid_time, A11, A12),
    each("(^|[^\\d:])(\\d{1,2}):([0-5]\\d)(?::([0-5]\\d))?\\s*(AM|PM)(?![A-Za-z])", [i], T, fu_ampm, A12, A13),
    each("(^|[^\\d/])([+\\-−]?\\d+/0+)(?!\\d)", [], T, fu_group(2, "fraction has a zero denominator", fraction, error), A13, A14),
    each("(^|[^A-Za-z\\d])([+\\-]?\\d+(?:[.,]\\d+)?[eE][+\\-]?)(?!\\d)", [], T, fu_malformed_sci, A14, A15),
    each("(^|[^\\d.])(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})(?:/(\\d{1,3}))?(?::(\\d{1,6}))?(?![\\d.])", [], T, fu_ipv4, A15, A16),
    each("\\bgeo\\s*:\\s*([+\\-]?\\d{1,3}(?:\\.\\d+)?)\\s*[,;]\\s*([+\\-]?\\d{1,3}(?:\\.\\d+)?)(?:\\s*[,;]\\s*[+\\-]?\\d+(?:\\.\\d+)?)?", [i], T, fu_geo, A16, A17),
    each("(\\d{1,3})\\s*°\\s*(\\d{1,2})\\s*(?:′|')\\s*(\\d{1,2})\\s*(?:″|\")\\s*([NSEW])", [i], T, fu_dms, A17, A18),
    each("(^|[^А-Яа-яЄєІіЇїҐґ])(кв|обл|ст|р|м|с|в|п)\\.(?![а-яіїєґ])", [i], T, fu_abbr(T), A18, A19),
    (   Opts \== none, opt(Opts, input_tolerance, asr)
    ->  each("\\b[A-Za-z][A-Za-z'’-]*\\b", [], T, fu_asr(Opts), A19, A20)
    ;   A20 = A19
    ),
    word_spans(T, WSs), foldl(fu_word(Opts, T), WSs, A20, A21),
    each("\\b[MDCLXVI]{2,}\\b", [], T, fu_roman, A21, A22),
    each("\\bISBN(?:-1[03])?\\s*[:№#]?\\s*((?:97[89][ -]?)?[0-9Xx](?:[ -]?[0-9Xx]){8,12})\\b", [i], T, fu_checked(1, valid_isbn, "invalid ISBN checksum or length"), A22, A23),
    each("\\bISSN(?:-L)?\\s*[:№#]?\\s*(\\d{4}[ -]?\\d{3}[\\dXx])\\b", [i], T, fu_checked(1, valid_issn, "invalid ISSN checksum"), A23, A24),
    each("\\b[A-Z]{2}[ -]?\\d{2}(?:[ -]?[A-Z0-9]){11,30}\\b", [i], T, fu_checked(0, valid_iban, "invalid IBAN checksum or length"), A24, A25),
    each("\\bVIN\\s*[:№#]?\\s*([A-HJ-NPR-Z0-9]{17})\\b", [i], T, fu_checked(1, valid_vin, "invalid VIN checksum"), A25, A26),
    each("(^|[^A-Za-zА-Яа-яЄєІіЇїҐґ])((?:номер\\s+картки|картка|картку|картки|карта|карту)\\s+(\\d(?:[ -]?\\d){11,18}))(?!\\d)", [i], T, fu_card, A26, A27),
    each("\\b(?:([0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12})|UUID\\s*[:=]?\\s*([0-9A-Fa-f]{32}))\\b", [i], T, fu_uuid, A27, A28),
    each("\\b((?:SHA-?(?:1|224|256|384|512)|SHA3-?(?:256|512)|BLAKE2[bs]|MD5))\\s*[:=]?\\s*([0-9A-Fa-f]{1,128})\\b", [i], T, fu_hash, A28, A29),
    each("(?:№\\s*[A-Za-zА-Яа-яЄєІіЇїҐґ0-9]+(?:[-/][A-Za-zА-Яа-яЄєІіЇїҐґ0-9]+)+|(?:ЄДРПОУ|РНОКПП|ІПН|ЄРДР)\\.?\\s*[:№#]?\\s*\\d{6,20}|паспорт\\s+[A-Za-zА-Яа-яЄєІіЇїҐґ]{2}\\s*\\d{6,9}|(?:номер\\s+картки|картка|картку|картки|карта|карту)\\s*\\d(?:[ -]?\\d){11,18}|\\b[A-Z]{2}[ -]?\\d{2}(?:[ -]?[A-Z0-9]){11,30}\\b|\\b(?:UUID\\s*[:=]?\\s*)?(?:[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}|[0-9A-Fa-f]{32})\\b|\\b(?:SHA-?(?:1|224|256|384|512)|SHA3-?(?:256|512)|BLAKE2[bs]|MD5)\\s*[:=]?\\s*[0-9A-Fa-f]{1,128}\\b|\\b(?:ISBN|ISSN(?:-L)?|VIN|SWIFT|BIC)\\b\\s*[:№#]?\\s*[A-Z0-9 -]{8,32})", [i], T, fu_whole("structured identifier (domain-specific reading may vary)", identifier, info), A29, A30),
    each("\\b[A-Za-z0-9._%+\\-]+@(?:\\s|$|[^\\s@.]+(?:\\s|$)|[^\\s@]*\\.\\s)", [], T, fu_whole("malformed email-like contact", web, warning), A30, A31),
    each("\\bhttps?://(?:\\s|$)|\\bwww\\.(?:\\s|$)", [i], T, fu_whole("malformed URL-like token", web, warning), A31, A32),
    each("(^|[^\\d.,:A-Za-z\\u{0080}-\\u{10FFFF}])(\\d+(?:[.,]\\d+)?)\\s*([A-Za-z\\u{0400}-\\u{04FF}]{1,6})(?![A-Za-z\\u{0400}-\\u{04FF}])", [], T, fu_unit(T), A32, A33),
    each("(^|[^\\d.,])(\\d{4})(?!\\d|[.,]\\d)", [], T, fu_four_digit(T), A33, A34),
    unit_alt(UA), append(["^\\s*(?:", UA, "|%|грн|коп|рік|року|році|тис|млн|млрд|[-–—])"], CueAfter),
    re_find_all("(^|[^\\d.,:%\\-])(\\d{1,4})(?![\\d.,:%/\\-])", T, SMs), foldl(fu_short(T, CueAfter), SMs, A34, A35),
    each("(^|[^А-Яа-яЄєІіЇїҐґ-])(близько|понад|перед|між|над|під|при|після|без|від|до|із|у|в|на|з)\\s+(\\d{1,6})\\s+([^\\s\\d,.;:!?()]{3,})", [i], T, fu_agreement, A35, A36),
    re_find_all("\\b(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})(?:/(\\d{1,3}))?(?::(\\d{1,5}))?\\b", T, NMs),
    findall(S-E, (member(M, NMs), fu_valid_net(M), m_span(M, 0, S, E)), Nets),
    findall(S-E, (member(span(S, E, _, C, _), A36), memberchk(C, [identifier, time])), Structured),
    include(fu_keep(Nets, Structured), A36, Kept),
    fu_sort(Kept, Sorted),
    maplist(fu_out(T), Sorted, Spans).

fu_keep(Nets, Structured, span(S, E, _, C, _)) :-
    \+ ( memberchk(C, [date, fraction, bare_number]), member(NS-NE, Nets), NS =< S, NE >= E ),
    (   \+ memberchk(C, [bare_number, unit, foreign_word, time]) -> true
    ;   \+ ( member(SS-SE, Structured), SS =< S, SE >= E, ( SS =\= S ; SE =\= E ) )
    ).

fu_sort(L, Sorted) :- findall(k(S, E, I)-X, (nth0(I, L, X), X = span(S, E, _, _, _)), Keyed), msort(Keyed, KS), findall(X, member(_-X, KS), Sorted).

%  Char offsets -> UTF-8 byte offsets, plus the covered text.
fu_out(T, span(S, E, R, C, V), span(BS, BE, Txt, R, C, V)) :-
    length(Pre, S), append(Pre, Rest, T), L is E - S, length(Txt, L), append(Txt, _, Rest),
    utf8_len(Pre, BS), utf8_len(Txt, BL), BE is BS + BL.
utf8_len(Cs, N) :- foldl(u8, Cs, 0, N).
u8(C, A0, A) :- char_code(C, X), ( X < 0x80 -> K = 1 ; X < 0x800 -> K = 2 ; X < 0x10000 -> K = 3 ; K = 4 ), A is A0 + K.

fu_whole(R, C, V, M, A0, A) :- m_span(M, 0, S, E), add(S, E, R, C, V, A0, A).
fu_group(G, R, C, V, M, A0, A) :- m_span(M, G, S, E), add(S, E, R, C, V, A0, A).

fu_colon(M, A0, A) :-
    fu_num(M, 2, H), fu_num(M, 3, Mi),
    (   H > 23, \+ ( H =:= 24, Mi =:= 0 ) -> A = A0
    ;   m_span(M, 2, S, _), m_span(M, 3, _, E), add(S, E, "ambiguous colon pair (clock time or ratio)", time, warning, A0, A)
    ).

fu_numeric_date(M, A0, A) :-
    fu_num(M, 2, D), fu_num(M, 3, Mo), fu_num(M, 4, Y), m_span(M, 2, S, _), m_span(M, 4, _, E),
    (   ( D < 1 ; D > 31 ; Mo < 1 ; Mo > 12 ) -> add(S, E, "invalid or ambiguous numeric date", date, error, A0, A)
    ;   \+ valid_date(D, Mo, Y) -> add(S, E, "calendar-invalid date (day does not exist in that month)", invalid_date, error, A0, A)
    ;   A = A0
    ).

fu_iso_date(M, A0, A) :-
    fu_num(M, 2, Y), fu_num(M, 3, Mo), ( m_matched(M, 4) -> fu_num(M, 4, D) ; D = 1 ),
    (   Mo >= 1, Mo =< 12, ( \+ m_matched(M, 4) ; valid_date(D, Mo, Y) ) -> A = A0
    ;   m_span(M, 2, S, _), m_span(M, 0, _, E), add(S, E, "invalid ISO date", invalid_date, error, A0, A)
    ).

fu_iso_week(M, A0, A) :-
    fu_num(M, 1, Y), fu_num(M, 2, W), ( m_matched(M, 3) -> fu_num(M, 3, D) ; D = 1 ),
    (   iso_week_valid(Y, W), D >= 1, D =< 7 -> A = A0
    ;   fu_whole("invalid ISO week date", invalid_date, error, M, A0, A)
    ).
iso_week_valid(Y, W) :-
    W >= 1, W =< 53,
    (   W =< 52 -> true
    ;   P is Y - 1, J is (P + P // 4 - P // 100 + P // 400 + 1) mod 7,
        ( J =:= 4 -> true ; J =:= 3, Y mod 4 =:= 0, ( Y mod 100 =\= 0 -> true ; Y mod 400 =:= 0 ) )
    ).

fu_iso_ordinal(M, A0, A) :-
    fu_num(M, 1, Y), fu_num(M, 2, D), ( Y mod 4 =:= 0, ( Y mod 100 =\= 0 ; Y mod 400 =:= 0 ) -> Max = 366 ; Max = 365 ),
    ( D >= 1, D =< Max -> A = A0 ; fu_whole("invalid ISO ordinal date", invalid_date, error, M, A0, A) ).

tz_ok(H, Mi) :- Mi =< 59, ( H < 14 ; H =:= 14, Mi =:= 0 ), !.
fu_tz(M, A0, A) :- fu_num(M, 2, H), fu_num(M, 3, Mi), ( tz_ok(H, Mi) -> A = A0 ; fu_whole("invalid timezone offset", time, error, M, A0, A) ).
fu_bare_tz(M, A0, A) :-
    fu_num(M, 3, H), fu_num(M, 4, Mi),
    ( tz_ok(H, Mi) -> A = A0 ; m_span(M, 2, S, _), m_span(M, 4, _, E), add(S, E, "invalid timezone offset", time, error, A0, A) ).

fu_iana(M, A0, A) :-
    m_cap(M, 2, Z), lower(Z, L),
    (   memberchk(L, ["europe/kyiv", "europe/london", "europe/warsaw", "america/new_york", "america/los_angeles", "asia/tokyo"]) -> A = A0
    ;   fu_group(2, "unrecognized IANA timezone name", time, warning, M, A0, A)
    ).

fu_invalid_time(M, A0, A) :-
    fu_num(M, 2, H), fu_num(M, 3, Mi), ( m_matched(M, 4) -> fu_num(M, 4, S) ; S = 0 ),
    (   ( H =< 23 ; H =:= 24, Mi =:= 0, S =:= 0 ), Mi =< 59, S =< 59 -> A = A0
    ;   m_span(M, 2, St, _), m_span(M, 0, _, E), add(St, E, "invalid clock time", time, error, A0, A)
    ).

fu_ampm(M, A0, A) :-
    fu_num(M, 2, H), ( H >= 1, H =< 12 -> A = A0 ; m_span(M, 2, S, _), m_span(M, 0, _, E), add(S, E, "invalid 12-hour clock time", time, error, A0, A) ).

fu_malformed_sci(M, A0, A) :-
    m_cap(M, 2, V), ( re_test("^802\\.\\d{1,2}[eE]$", V) -> A = A0 ; fu_group(2, "malformed scientific notation", scientific, warning, M, A0, A) ).

fu_ipv4(M, A0, A) :-
    (   ( between(2, 5, I), fu_num(M, I, V), V > 255 ; m_matched(M, 6), fu_num(M, 6, P), P > 32 ; m_matched(M, 7), fu_num(M, 7, Q), Q > 65535 )
    ->  m_span(M, 2, S, _), m_span(M, 0, _, E), add(S, E, "invalid IP address, CIDR prefix, or port", network, error, A0, A)
    ;   A = A0
    ).

fu_coord_abs(T, V) :- replace_all(",", ".", T, T1), ( T1 = [('+')|T2] -> true ; T2 = T1 ), catch(number_chars(V0, T2), _, fail), V is abs(V0).
fu_geo(M, A0, A) :-
    m_cap(M, 1, La), m_cap(M, 2, Lo),
    (   fu_coord_abs(La, X), fu_coord_abs(Lo, Y), X =< 90, Y =< 180 -> A = A0
    ;   fu_whole("coordinate outside latitude or longitude bounds", coordinate, error, M, A0, A)
    ).

fu_dms(M, A0, A) :-
    m_cap(M, 4, Mk), lower(Mk, L), ( ( L == "n" ; L == "s" ) -> Lim = 90 ; Lim = 180 ),
    fu_num(M, 1, D), fu_num(M, 2, Mi), fu_num(M, 3, S),
    (   D =< Lim, Mi =< 59, S =< 59, ( D < Lim ; Mi =:= 0, S =:= 0 ) -> A = A0
    ;   fu_whole("invalid degrees, minutes, or seconds coordinate", coordinate, error, M, A0, A)
    ).

multisense("р", "рік / рядок / річка").
multisense("м", "метр / місто").
multisense("с", "секунда / село / сторінка").
multisense("в", "вік / вулиця / прийменник").
multisense("кв", "квартира / квартал / квадратний").
multisense("ст", "століття / стаття / станція / сторінка").
multisense("п", "пункт / пан / поверх").
multisense("обл", "область / обліковий").

fu_abbr(T, M, A0, A) :-
    m_span(M, 2, S, E0),
    length(Pre, S), append(Pre, _, T), reverse(Pre, RP), fu_drop_spaces(RP, RP1),
    (   RP1 = [C|_], digit(C) -> A = A0
    ;   m_cap(M, 2, K0), lower(K0, K), multisense(K, Senses)
    ->  E is E0 + 1, cat(["ambiguous abbreviation (", Senses, ")"], R), add(S, E, R, ambiguous_abbreviation, warning, A0, A)
    ;   A = A0
    ).
fu_drop_spaces([' '|Cs], R) :- !, fu_drop_spaces(Cs, R).
fu_drop_spaces(Cs, Cs).

fu_asr(Opts, M, A0, A) :-
    m_whole(M, Tok), lower(Tok, L),
    (   ( english_reading(L, _) ; opt(Opts, vocabulary, V), memberchk(L-_, V) ) -> A = A0
    ;   asr_resolve_english(L, _, _)
    ->  fu_whole("approximate match: token resolved to the closest known reading", approximate_match, info, M, A0, A)
    ;   A = A0
    ).

% --- words: mixed script and foreign words ----------------------------------

word_spans(T, Spans) :- ws(T, 0, Spans).
ws([], _, []).
ws([C|Cs], I, Spans) :-
    (   fu_uncertain_char(C)
    ->  ws_take([C|Cs], I, E, HasL, Rest), ( HasL == true -> Spans = [I-E|S1] ; Spans = S1 ), ws(Rest, E, S1)
    ;   I1 is I + 1, ws(Cs, I1, Spans)
    ).
fu_uncertain_char(C) :- ( latin(C) -> true ; is_uk(C) -> true ; is_word_joiner(C) ).
ws_take(Cs, I, E, HasL, Rest) :- ws_take_(Cs, I, E, false, HasL, Rest).
ws_take_([C|Cs], I, E, H0, H, Rest) :-
    fu_uncertain_char(C), !,
    ( ( latin(C) ; is_uk(C), \+ is_word_joiner(C) ) -> H1 = true ; H1 = H0 ),
    I1 is I + 1, ws_take_(Cs, I1, E, H1, H, Rest).
ws_take_(Rest, I, I, H, H, Rest).

ascii_acronym(T) :- length(T, L), L >= 2, L =< 6, forall(member(C, T), latin_upper(C)).

fu_word(Opts, T, S-E, A0, A) :-
    L is E - S, length(Pre, S), append(Pre, Rest, T), length(Tok, L), append(Tok, After, Rest),
    ( member(C, Tok), latin(C) -> HL = true ; HL = false ),
    ( member(C2, Tok), is_uk(C2), \+ is_word_joiner(C2) -> HU = true ; HU = false ),
    (   HL == true, HU == true -> add(S, E, "mixed-script word (possible typo or spoofing)", mixed_script, error, A0, A1)
    ;   A1 = A0
    ),
    (   HL == true, HU == false, Tok = [F|_], latin(F),
        lower(Tok, Low),
        \+ ascii_acronym(Tok), \+ english_reading(Low, _),
        \+ ( Opts \== none, opt(Opts, vocabulary, V), memberchk(Low-_, V) ),
        \+ ( last(Pre, P), is_uk(P) ), \+ ( After = [N|_], is_uk(N) )
    ->  add(S, E, "foreign word (transliteration is approximate)", foreign_word, info, A1, A)
    ;   A = A1
    ).

fu_roman(M, A0, A) :-
    m_whole(M, T),
    (   \+ memberchk(T, ["CD", "DVD", "MD", "DC", "MC", "MI", "MM", "DI", "DIV", "MIX", "CIV", "LCD"]), roman_valid(T)
    ->  fu_whole("Roman numeral (case defaults to nominative)", roman_numeral, info, M, A0, A)
    ;   A = A0
    ).

fu_checked(G, Check, R, M, A0, A) :-
    m_cap(M, G, V), ( call(Check, V) -> A = A0 ; fu_whole(R, identifier, error, M, A0, A) ).

fu_card(M, A0, A) :- m_cap(M, 3, V), ( valid_luhn(V) -> A = A0 ; fu_group(2, "invalid payment-card checksum", identifier, error, M, A0, A) ).
fu_uuid(M, A0, A) :-
    ( m_matched(M, 1) -> m_cap(M, 1, V) ; m_cap(M, 2, V) ),
    ( valid_uuid(V) -> A = A0 ; fu_whole("invalid UUID version or variant", identifier, error, M, A0, A) ).
fu_hash(M, A0, A) :-
    m_cap(M, 1, Alg), m_cap(M, 2, V),
    (   compact_upper(Alg, AU), hash_length(AU, L), compact_upper(V, VU), length(VU, L), forall(member(C, VU), hexd(C)) -> A = A0
    ;   fu_whole("hash length does not match its algorithm", identifier, error, M, A0, A)
    ).
hash_length("MD5", 32). hash_length("SHA1", 40). hash_length("SHA224", 56). hash_length("SHA256", 64).
hash_length("SHA384", 96). hash_length("SHA512", 128). hash_length("SHA3256", 64). hash_length("SHA3512", 128).
hash_length("BLAKE2S", 64). hash_length("BLAKE2B", 128).

% --- validators -------------------------------------------------------------

compact_upper(V, U) :- include(fu_alnum, V, A), maplist(upper_char, A, U).
fu_alnum(C) :- ( digit(C) ; latin(C) ), !.
hexd(C) :- ( digit(C) ; memberchk(C, "ABCDEFabcdef") ), !.
dval(C, V) :- char_code(C, X), V is X - 0'0.

valid_issn(V) :-
    compact_upper(V, C), length(C, 8),
    findall(W-Ch, (nth1(I, C, Ch), W is 9 - I), Ps),
    foldl(issn_acc, Ps, 0, S), S mod 11 =:= 0.
issn_acc(W-Ch, A0, A) :- ( digit(Ch) -> dval(Ch, D) ; Ch == 'X', W =:= 1 -> D = 10 ), A is A0 + W * D.

iban_len("AL", 28). iban_len("AD", 24). iban_len("AT", 20). iban_len("AZ", 28). iban_len("BH", 22).
iban_len("BE", 16). iban_len("BA", 20). iban_len("BR", 29). iban_len("BG", 22). iban_len("CR", 22).
iban_len("HR", 21). iban_len("CY", 28). iban_len("CZ", 24). iban_len("DK", 18). iban_len("DO", 28).
iban_len("EE", 20). iban_len("FO", 18). iban_len("FI", 18). iban_len("FR", 27). iban_len("GE", 22).
iban_len("DE", 22). iban_len("GI", 23). iban_len("GR", 27). iban_len("GL", 18). iban_len("GT", 28).
iban_len("HU", 28). iban_len("IS", 26). iban_len("IE", 22). iban_len("IL", 23). iban_len("IT", 27).
iban_len("JO", 30). iban_len("KZ", 20). iban_len("XK", 20). iban_len("KW", 30). iban_len("LV", 21).
iban_len("LB", 28). iban_len("LI", 21). iban_len("LT", 20). iban_len("LU", 20). iban_len("MT", 31).
iban_len("MR", 27). iban_len("MU", 30). iban_len("MC", 27). iban_len("MD", 24). iban_len("ME", 22).
iban_len("NL", 18). iban_len("MK", 19). iban_len("NO", 15). iban_len("PK", 24). iban_len("PS", 29).
iban_len("PL", 28). iban_len("PT", 25). iban_len("QA", 29). iban_len("RO", 24). iban_len("LC", 32).
iban_len("SM", 27). iban_len("ST", 25). iban_len("SA", 24). iban_len("RS", 22). iban_len("SC", 31).
iban_len("SK", 24). iban_len("SI", 19). iban_len("ES", 24). iban_len("SE", 24). iban_len("CH", 21).
iban_len("TL", 23). iban_len("TN", 24). iban_len("TR", 26). iban_len("UA", 29). iban_len("AE", 23).
iban_len("GB", 22). iban_len("VA", 22). iban_len("VG", 24).

valid_iban(V) :-
    compact_upper(V, C), length(C, L), L >= 15, L =< 34,
    C = [A, B, D1, D2|Rest], latin_upper(A), latin_upper(B), digit(D1), digit(D2),
    ( iban_len([A, B], Len) -> L =:= Len ; true ),
    append(Rest, [A, B, D1, D2], Rot),
    foldl(iban_acc, Rot, 0, R), R =:= 1.
iban_acc(Ch, A0, A) :-
    ( digit(Ch) -> dval(Ch, D), A is (A0 * 10 + D) mod 97
    ; latin_upper(Ch), char_code(Ch, X), D is X - 0'A + 10, A is (A0 * 100 + D) mod 97 ).

valid_luhn(V) :-
    forall(member(C, V), ( digit(C) ; C == ' ' ; C == ('-') )),
    include(digit, V, Ds), length(Ds, L), L >= 12, L =< 19,
    reverse(Ds, R), luhn(R, 0, 0, S), S mod 10 =:= 0.
luhn([], _, S, S).
luhn([C|Cs], I, S0, S) :-
    dval(C, D), ( I mod 2 =:= 1 -> D2 is D * 2, ( D2 > 9 -> X is D2 - 9 ; X = D2 ) ; X = D ),
    S1 is S0 + X, I1 is I + 1, luhn(Cs, I1, S1, S).

valid_vin(V) :-
    compact_upper(V, C), length(C, 17), \+ ( member(X, C), memberchk(X, "IOQ") ),
    (   C = [F|_], \+ ( F @>= '1', F @=< '5' ) -> true
    ;   Ws = [8, 7, 6, 5, 4, 3, 2, 10, 0, 9, 8, 7, 6, 5, 4, 3, 2],
        maplist(vin_val, C, Vs), foldl(vin_acc, Vs, Ws, 0, S), Rm is S mod 11,
        ( Rm =:= 10 -> E = 'X' ; number_chars(Rm, [E]) ), nth0(8, C, E)
    ).
vin_val(Ch, V) :-
    char_code(Ch, X),
    (   digit(Ch) -> V is X - 0'0
    ;   Ch @>= 'A', Ch @=< 'H' -> V is X - 0'A + 1
    ;   Ch @>= 'J', Ch @=< 'N' -> V is X - 0'J + 1
    ;   Ch == 'P' -> V = 7
    ;   Ch == 'R' -> V = 9
    ;   Ch @>= 'S', Ch @=< 'Z' -> V is X - 0'S + 2
    ).
vin_acc(V, W, A0, A) :- A is A0 + V * W.

valid_uuid(V) :-
    compact_upper(V, C), length(C, 32), forall(member(X, C), hexd(X)),
    (   forall(member(X, C), X == '0') -> true
    ;   nth0(12, C, A), A @>= '1', A @=< '8', nth0(16, C, B), memberchk(B, "89AB")
    ).


% --- units, years, bare numbers, agreement ----------------------------------

known_unit_word(W) :-
    (   memberchk(W, ["грн", "коп", "btc", "eth", "usdt", "bnb", "у", "в", "і", "й", "та", "до", "від", "на",
                      "за", "з", "із", "зі", "по", "для", "р", "рр", "тис", "млн", "млрд", "трлн", "рік",
                      "року", "році", "раз", "рази", "разів"]) -> true
    ;   currency(Code, _, _, MO, MF, MM, _, SO, SF, SM, _, _, _),
        ( atom_chars(Code, C0), lower(C0, W) ; member(F, [MO, MF, MM, SO, SF, SM]), lower(F, W) ) -> true
    ).

is_unit(Cs) :- atom_chars(A, Cs), unit(A, _, _, _, _, _), !.
is_noun(Cs) :- atom_chars(A, Cs), noun(A, _, _, _, _), !.

fu_unit(T, M, A0, A) :-
    m_cap(M, 3, U0), lower(U0, U), m_cap(M, 2, Num), m_span(M, 2, S, NE), m_span(M, 3, US, E),
    (   append("802.", _, Num), length(Num, NL), NL =< 6 -> A = A0
    ;   U == "g", Num = [D], D @>= '2', D @=< '6' -> A = A0
    ;   ( is_unit(U0) ; is_unit(U) ; known_unit_word(U) ; is_noun(U) ; ascii_acronym(U0) ) -> A = A0
    ;   length(Num, 4), NE < US, digits_value(Num, YV), YV >= 1000, YV =< 2099, U0 = [F|_], is_uk(F), \+ upper_uk(F) -> A = A0
    ;   length(U0, UL), UL > 3, forall(member(X, U0), (is_uk(X), \+ upper_uk(X))) -> A = A0
    ;   length(Pre, E), append(Pre, [('/')|Den0], T), fu_den(Den0, Den), append(U0, [('/')|Den], Full),
        ( is_unit(Full) ; lower(Full, FL), is_unit(FL) ; append(Base, "/c", Full), append(Base, "/с", B2), is_unit(B2) ) -> A = A0
    ;   add(S, E, "unknown unit or unsupported unit spelling", unit, warning, A0, A)
    ).
fu_den(Cs, Den) :- fu_den_(Cs, 0, Den).
fu_den_([C|Cs], N, [C|D]) :- N < 4, ( latin(C) ; is_uk(C), \+ is_word_joiner(C) ), !, N1 is N + 1, fu_den_(Cs, N1, D).
fu_den_(_, _, []).

fu_four_digit(T, M, A0, A) :-
    fu_num(M, 2, N), m_span(M, 2, S, E),
    (   N >= 1000, N =< 2099
    ->  length(Pre, E), append(Pre, After, T), fu_take_bytes(After, 16, Look),
        ( re_test("^\\s*(?:рік|року|році|р\\.|рр\\.|ст\\.)", Look) -> A = A0
        ; add(S, E, "four-digit number (year or cardinal?)", bare_number, warning, A0, A) )
    ;   A = A0
    ).
%  The reference looks at the next 16 bytes.
fu_take_bytes([], _, []).
fu_take_bytes([C|Cs], B, Out) :- u8(C, 0, K), ( K =< B -> B1 is B - K, Out = [C|O1], fu_take_bytes(Cs, B1, O1) ; Out = [] ).

governor(W) :- memberchk(W, ["близько", "понад", "менше", "більше", "від", "до", "із", "з", "без", "після", "к", "у",
                            "в", "о", "об", "при", "над", "під", "перед", "між"]).

fu_short(T, Cue, M, A0, A) :-
    m_cap(M, 2, Ds), m_span(M, 2, S, E),
    (   seen(S, E, A0) -> A = A0
    ;   Ds = ['0', _|_] -> A = A0
    ;   length(Pre, S), append(Pre, After0, T), length(Ds, L), length(DsT, L), append(DsT, After, After0),
        (   reverse(Pre, RP), fu_trailing_word(RP, W), W \== [], lower(W, WL), governor(WL) -> A = A0
        ;   re_test_i(Cue, After) -> A = A0
        ;   add(S, E, "bare number (case / cardinal-vs-ordinal undetermined)", bare_number, warning, A0, A)
        )
    ).
fu_trailing_word(RP, W) :- fu_tw(RP, RW), reverse(RW, W).
fu_tw([C|Cs], [C|W]) :- ( uk_letter(C), C \== '\'' ), !, fu_tw(Cs, W).
fu_tw(_, []).

fu_agreement(M, A0, A) :-
    m_cap(M, 4, N0), lower(N0, N),
    (   ( is_noun(N) ; is_unit(N0) ; is_unit(N) ; counted_oblique(N, _) ) -> A = A0
    ;   m_span(M, 3, S, _), m_span(M, 4, _, E), add(S, E, "number-noun agreement not verified (noun outside lexicon)", agreement, info, A0, A)
    ).

fu_valid_net(M) :-
    forall(between(1, 4, I), (fu_num(M, I, V), V =< 255)),
    ( m_matched(M, 5) -> fu_num(M, 5, P), P =< 32 ; true ),
    ( m_matched(M, 6) -> fu_num(M, 6, Q), Q =< 65535 ; true ).
