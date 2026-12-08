%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(pipeline, [ tn_normalize/3, preset_options/2 ]).
:- use_module(lib/chars).
:- use_module(lib/regex).
:- use_module(lib/util).
:- use_module(lib/lexicon).
:- use_module(passes/structural).
:- use_module(passes/abbreviations).
:- use_module(passes/context).
:- use_module(passes/ordinals).
:- use_module(passes/protect).
:- use_module(passes/units).
:- use_module(passes/currency).
:- use_module(passes/dates).
:- use_module(passes/ranges).
:- use_module(passes/identifiers).
:- use_module(passes/alphanumeric).
:- use_module(passes/asr).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  The normalization pipeline: the pass order of the crate's normalize_with().
    tn_normalize(+Options, +InChars, -OutChars). Options is a list of
    Key=Value pairs (see util:default_opt/2); preset_options/2 gives the
    crate's presets. */

preset_options(default, []).
preset_options(tts_friendly, [range_style=from_to, phone_style=digit_by_digit,
                              date_style=spoken, quote_style=strip]).
preset_options(conservative, [repair_homoglyphs=false, expand_known_acronyms=false,
                              spell_unknown_acronyms=false, normalize_english_words=false,
                              transliterate_latin=false, symbol_style=preserve]).
preset_options(search_indexing, [quote_style=straight, spell_unknown_acronyms=false,
                                 normalize_english_words=false, transliterate_latin=false,
                                 symbol_style=preserve]).

%  tn_normalize/3 normalizes only the parts of the text that can change: words
%  that contain anything but lowercase Ukrainian letters (digits, Latin,
%  capitals, punctuation other than a comma after a word, symbols), with
%  M = 4 words of context on each side. Stretches of plain lowercase words
%  further away come through unchanged; nothing in the pipeline rewrites
%  them without such a trigger nearby. Texts where a construct can span far
%  (quotes, brackets, markup, line breaks), ASR tolerance and user
%  vocabularies go through the whole pipeline, as do texts with little to
%  skip. The option window=false turns this off.
tn_normalize(O, In, Out) :-
    (   \+ memberchk(window=false, O),
        \+ opt(O, input_tolerance, asr),
        \+ ( opt(O, vocabulary, V), V \== [] ),
        \+ ( member(C, In), memberchk(C, "\"`«»„“”‘’()[]{}<>\n\r\t") ),
        split_on(' ', In, Ws),
        maplist(word_live, Ws, Flags),
        windows(Flags, 4, Live0),
        close_gaps(Live0, 8, Live),
        skipped_enough(Live, 12)
    ->  segments(Ws, Live, Segs),
        maplist(segment_out(O), Segs, Parts),
        join_with(" ", Parts, Out)
    ;   tn_normalize_full(O, In, Out)
    ).

%  A word is inert if it is Ukrainian letters with inner apostrophes, all
%  lowercase or with a capital first letter, optionally followed by one of
%  , . ! ? : ; (a word with a final dot only if it is not an abbreviation).
word_live(W, Live) :- ( inert_word(W) -> Live = false ; Live = true ).
inert_word(W) :-
    W = [C|Cs], ( inert_letter(C) -> true ; upper_letter(C) ), Cs \== [],
    (   append(Core, [P], W), memberchk(P, ",.!?:;")
    ->  ( P == ('.') -> \+ dotted_abbreviation(W) ; true )
    ;   Core = W
    ),
    Core = [_|Rest], Rest \== [], inert_rest(Rest).
inert_rest([C]) :- !, inert_letter(C).
inert_rest([C|Cs]) :- ( inert_letter(C) -> true ; C == '\'', Cs = [N|_], inert_letter(N) ), inert_rest(Cs).
inert_letter(C) :- memberchk(C, "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя").
upper_letter(C) :- memberchk(C, "АБВГҐДЕЄЖЗИІЇЙКЛМНОПРСТУФХЦЧШЩЬЮЯ").

%  "word." that is an abbreviation key ("ст.", "р."), case ignored.
:- dynamic(abbr_dot_built/0).
:- dynamic(abbr_dot/1).
dotted_abbreviation(W) :-
    (   abbr_dot_built -> true
    ;   forall(( abbreviation(K, _), lower(K, KL), atom_chars(A, KL) ), assertz(abbr_dot(A))),
        assertz(abbr_dot_built)
    ),
    lower(W, WL), atom_chars(A, WL), abbr_dot(A), !.

%  Live words, widened by M on each side.
windows(Flags, M, Live) :-
    reach(Flags, M, -1, Fwd),
    reverse(Flags, RFlags), reach(RFlags, M, -1, RBwd), reverse(RBwd, Bwd),
    maplist(either, Fwd, Bwd, Live).

%  reach: true within M words after a live word (K counts down).
reach([], _, _, []).
reach([F|Fs], M, K0, [R|Rs]) :-
    ( F == true -> K = M ; K is K0 - 1 ),
    ( K >= 0 -> R = true ; R = false ),
    reach(Fs, M, K, Rs).
either(A, B, L) :- ( ( A == true ; B == true ) -> L = true ; L = false ).

%  Inert gaps shorter than G words between live parts are processed too:
%  one pipeline run costs more than a few extra words.
close_gaps(Flags, G, Out) :- gaps(Flags, G, start, Out).
gaps([], _, _, []) :- !.
gaps([true|Fs], G, _, [true|Out]) :- !, gaps(Fs, G, live, Out).
gaps(Fs, G, Prev, Out) :-
    take_false(Fs, Gap, Rest),
    length(Gap, N),
    (   Prev == live, Rest = [true|_], N < G -> fill(Gap, true, Fill) ; Fill = Gap ),
    append(Fill, Out1, Out),
    gaps(Rest, G, inert, Out1).
take_false([false|Fs], [false|Gap], Rest) :- !, take_false(Fs, Gap, Rest).
take_false(Rest, [], Rest).
fill([], _, []).
fill([_|Xs], V, [V|Ys]) :- fill(Xs, V, Ys).

skipped_enough(Live, Min) :- include(==(false), Live, Skip), length(Skip, K), K >= Min.

%  Consecutive words with the same flag: seg(Live, Words).
segments([], [], []).
segments([W|Ws], [F|Fs], [seg(F, [W|Same])|Segs]) :-
    same_flag(Ws, Fs, F, Same, Ws1, Fs1),
    segments(Ws1, Fs1, Segs).
same_flag([W|Ws], [F1|Fs], F, [W|Same], Ws1, Fs1) :- F1 == F, !, same_flag(Ws, Fs, F, Same, Ws1, Fs1).
same_flag(Ws, Fs, _, [], Ws, Fs).

segment_out(_, seg(false, Ws), T) :- join_with(" ", Ws, T).
segment_out(O, seg(true, Ws), T) :- join_with(" ", Ws, T0), tn_normalize_full(O, T0, T).

tn_normalize_full(O, In, Out) :-
    opt(O, numeric_date_order, DO), opt(O, validate_dates, VD),
    protect_opaque_markup(DO, VD, In, T1, P0),
    (   opt(O, currency_symbol_policy, preserve_ambiguous) -> protect_chars("$¥", T1, T2, P0, P1) ; T2 = T1, P1 = P0 ),
    (   DO == preserve_ambiguous -> protect_ambiguous_dates(T2, T3, P1, P2) ; T3 = T2, P2 = P1 ),
    opt(O, quote_style, QS), normalize_unicode(QS, T3, T4),
    normalize_typography(T4, T5),
    (   opt(O, input_tolerance, asr) -> canonicalize_asr(O, T5, T6) ; T6 = T5 ),
    foldl(math_variable, ["ρh"-" ро аш", "з α ="-"з альфою, що дорівнює",
                          "З α ="-"З альфою, що дорівнює", "α ="-"альфа ="], T6, T7),
    when_has(T7, "$¥", normalize_regional_currency_aliases, T8),
    ( contains(T8, "==") -> strip_mediawiki_headings(T8, T9) ; T9 = T8 ),
    (   opt(O, normalize_network_addresses, true), has_any(T9, ".:-") -> normalize_ip_addresses(T9, T10) ; T10 = T9 ),
    opt(O, range_style, RS),
    ( has_digit(T10) -> normalize_page_ranges(RS, T10, T11) ; T11 = T10 ),
    (   opt(O, normalize_english_words, true), has_digit(T11), has_latin(T11) -> resolutions(T11, T12) ; T12 = T11 ),
    (   opt(O, repair_homoglyphs, true), has_latin(T12) -> normalize_homoglyphs(T12, T13) ; T13 = T12 ),
    (   web_candidate(T13) -> normalize_web(T13, T14) ; T14 = T13 ),
    (   ( contains(T14, "кв.") ; contains(T14, "квартал") ; has_roman(T14) ) -> normalize_quarters(T14, T15) ; T15 = T14 ),
    ( memberchk(('.'), T15) -> normalize_addresses(T15, T16) ; T16 = T15 ),
    normalize_abbreviations(T16, T17),
    ( finance_candidate(T17) -> normalize_finance(false, T17, T18) ; T18 = T17 ),
    (   has_digit(T18) -> digit_passes(O, T18, T19)
    ;   ( has_roman(T18) ; contains(T18, "ХХ") ; contains(T18, "ХІ") ; contains(T18, "ІХ") )
    ->  normalize_ordinals(T18, T19)
    ;   T19 = T18
    ),
    (   \+ has_digit(T19), has_any(T19, "½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅐⅛⅜⅝⅞⅑⅒") -> normalize_fractions(T19, T20) ; T20 = T19 ),
    (   has_digit(T20), currency_candidate(T20)
    ->  normalize_currency(T20, T20a), normalize_overprecise_currency_decimals(T20a, T21)
    ;   T21 = T20
    ),
    normalize_finance(true, T21, T22),
    ( opt(O, expand_known_acronyms, true) -> normalize_known_acronyms(T22, T23) ; T23 = T22 ),
    ( opt(O, spell_unknown_acronyms, true) -> expand_abbreviations(T23, T24) ; T24 = T23 ),
    (   opt(O, symbol_style, expand)
    ->  ( memberchk(('+'), T24), has_digit(T24) -> normalize_math(T24, T25a) ; T25a = T24 ),
        ( symbol_candidate(T25a) -> normalize_symbols(T25a, T25) ; T25 = T25a )
    ;   T25 = T24
    ),
    (   has_digit(T25)
    ->  ( memberchk(('.'), T25) -> normalize_versions(T25, T26a) ; T26a = T25 ),
        ( ( memberchk((','), T26a) ; memberchk(('.'), T26a) ) -> normalize_decimals(T26a, T26b) ; T26b = T26a ),
        opt(O, phone_style, PS), normalize_phones(PS, T26b, T26c),
        ( ( memberchk(('-'), T26c) ; memberchk('−', T26c) ) -> normalize_negatives(T26c, T26d) ; T26d = T26c ),
        normalize_text_with_numbers(T26d, T26)
    ;   T26 = T25
    ),
    ( has_latin(T26), has_digit(T26) -> normalize_technical_alphanumeric(T26, T27) ; T27 = T26 ),
    (   opt(O, normalize_english_words, true), has_latin(T27)
    ->  opt(O, input_tolerance, Tol), normalize_english(O, Tol, T27, T28)
    ;   T28 = T27
    ),
    ( opt(O, transliterate_latin, true) -> transliterate_to_cyrillic(T28, T29) ; T29 = T28 ),
    trim_spaces(T29, T30),
    re_sub("[ \\t]+([,.;:!?])", T30, pl_cap1, T31),
    restore(P2, T31, Out).

pl_cap1(M, R) :- m_cap(M, 1, R).

digit_passes(O, T0, Out) :-
    opt(O, range_style, RS), opt(O, phone_style, PS), opt(O, parse_thousand_separators, PT),
    opt(O, date_style, DS), opt(O, validate_dates, VD), opt(O, numeric_date_order, DO),
    opt(O, colon_style, CS),
    (   grouped_currency(T0) -> normalize_currency(T0, T1) ; T1 = T0 ),
    normalize_number_groups(PT, T1, T2),
    normalize_identifiers(T2, T3),
    normalize_cyrillic_alphanumeric(T3, T4),
    normalize_phones(PS, T4, T5),
    normalize_scientific(RS, T5, T6),
    normalize_dates(DS, VD, RS, DO, T6, T7),
    normalize_section_ranges(RS, T7, T8),
    normalize_ranges(RS, T8, T9),
    normalize_discourse_dates(T9, T10),
    normalize_coordinates(T10, T11),
    (   medical_candidate(T11) -> normalize_medical(T11, T12) ; T12 = T11 ),
    normalize_counted_noun_context(T12, T13),
    ( memberchk('%', T13) -> normalize_percent(T13, T14) ; T14 = T13 ),
    ( multiplier_candidate(T14) -> normalize_multipliers(true, T14, T15) ; T15 = T14 ),
    normalize_case_context(T15, T16),
    ( ( memberchk(('.'), T16) ; has_roman(T16) ) -> normalize_sections(T16, T17) ; T17 = T16 ),
    ( has_any(T17, ":-–—") -> normalize_time(CS, T17, T18) ; T18 = T17 ),
    normalize_counted_nouns(T18, T19),
    normalize_ordinal_triggers(T19, T20),
    ( has_any(T20, "-–—") -> normalize_compounds(T20, T21) ; T21 = T20 ),
    normalize_ordinals(T21, T22),
    ( has_any(T22, "/½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅐⅛⅜⅝⅞⅑⅒") -> normalize_fractions(T22, T23) ; T23 = T22 ),
    ( currency_candidate(T23) -> normalize_symbol_currency(T23, T24) ; T24 = T23 ),
    ( multiplier_candidate(T24) -> normalize_multipliers(false, T24, T25) ; T25 = T24 ),
    normalize_measurements(T25, Out).

math_variable(From-To, In, Out) :- ( contains(In, From) -> replace_all(From, To, In, Out) ; Out = In ).

when_has(T, Set, G, Out) :- ( has_any(T, Set) -> call(G, T, Out) ; Out = T ).

has_any(T, Set) :- member(C, T), memberchk(C, Set), !.
has_roman(T) :- member(C, T), memberchk(C, "MDCLXVI"), !.

web_candidate(T) :-
    (   has_any(T, "@#") -> true
    ;   has_latin(T), memberchk(('.'), T) -> true
    ;   member(K, ["http://", "https://", "ftp://", "www.", ".com", ".ua", ".org", ".net", ".info",
                   ".io", ".edu", ".gov", ".укр"]), contains(T, K) -> true
    ).

multiplier_candidate(T) :- member(K, ["тис", "млн", "млрд", "трлн"]), contains(T, K), !.

medical_candidate(T) :-
    (   has_any(T, "/°№℃℉\x212a\") -> true
    ;   member(K, ["мм рт", "раз", "тиск", "градус", "град.", "K", "К", "кельвін"]), contains(T, K) -> true
    ).

symbol_candidate(T) :-
    member(K, ["°", "℃", "℉", "\x212a\", "±", "≈", "≠", "≤", "≥", "×", "÷", "=", "<", ">", "‰", "§",
               "₿", "•", "·", "~", "&", "#", "_", "²", "³", "№"]),
    contains(T, K), !.

%  Progressive-scan resolutions: "1080p" -> "тисяча вісімдесят пі"
resolutions(T0, Out) :-
    re_sub("(^|[^A-Za-z0-9А-Яа-яЄєІіЇїҐґ])(480|576|720|1080|1440|2160|4320)[pP]-(якістю|якість)", T0, res_quality, T1),
    re_sub("(^|[^A-Za-z0-9А-Яа-яЄєІіЇїҐґ])(480|576|720|1080|1440|2160|4320)[pP](?![A-Za-z0-9])", T1, res_plain, Out).
res_quality(M, R) :- m_cap(M, 1, A), m_cap(M, 2, D), m_cap(M, 3, W), number_chars(N, D), nw(N, NW), cat([A, W, " ", NW, " пі"], R).
res_plain(M, R) :- m_cap(M, 1, A), m_cap(M, 2, D), number_chars(N, D), nw(N, NW), cat([A, NW, " пі"], R).

%  "== Heading ==" lines lose their markers.
strip_mediawiki_headings(T, Out) :-
    split_on('\n', T, Lines), maplist(strip_heading, Lines, Ls), join_with("\n", Ls, Out).
strip_heading(L, Out) :-
    trim_heading_ws(L, T),
    lead_eq(T, 0, NL, Body0), reverse(Body0, RB), lead_eq(RB, 0, NR, RBody), reverse(RBody, Body1),
    trim_heading_ws(Body1, Body),
    (   NL >= 2, NL =< 6, NL =:= NR, Body \== [] -> Out = Body ; Out = L ).
lead_eq(['='|Cs], N0, N, R) :- !, N1 is N0 + 1, lead_eq(Cs, N1, N, R).
lead_eq(Cs, N, N, Cs).
trim_heading_ws(L, T) :- drop_hws(L, A), reverse(A, RA), drop_hws(RA, RB), reverse(RB, T).
drop_hws([C|Cs], R) :- memberchk(C, " \t\r"), !, drop_hws(Cs, R).
drop_hws(Cs, Cs).
