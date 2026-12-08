%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(protect, [ protect_opaque_markup/5, protect_chars/5, protect_ambiguous_dates/4,
                     restore/3, protect_value/2, valid_isbn/1 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module(dates).
:- set_prolog_flag(double_quotes, chars).
:- thread_local(protected_span/2), thread_local(protect_counter/1).   % per call
%% END SWI HEADER
/*  Port of the protection step of pipeline.rs: markup, code, identifiers and
    impossible values are swapped for private-use sentinels before the passes
    run, and put back at the end. */

:- dynamic(protected_span/2).
:- dynamic(protect_counter/1).

protect_reset :- retractall(protected_span(_, _)), retractall(protect_counter(_)), assertz(protect_counter(0)).

protect_value(V, Key) :-
    ( protect_counter(N) -> true ; N = 0 ),
    retractall(protect_counter(_)), N1 is N + 1, assertz(protect_counter(N1)),
    X is 0xE100 + N, ( X =< 0xE0FF + 256 -> true ; true ), char_code(Mk, X),
    Key = ['\xE000\', Mk, '\xE001\'],
    assertz(protected_span(Key, V)).

%  restore(+State, +Text, -Out): newest first.
restore(_, T, Out) :-
    findall(K-V, protected_span(K, V), KVs0), reverse(KVs0, KVs),
    foldl(restore_one, KVs, T, Out).
restore_one(K-V, T, Out) :- ( contains(T, K) -> replace_all(K, V, T, Out) ; Out = T ).

pr_whole(M, R) :- m_whole(M, W), protect_value(W, R).
pr_cap1_rest(M, R) :- m_cap(M, 1, A), m_whole(M, W), append(A, Rest, W), protect_value(Rest, K), append(A, K, R).

protect_chars(Set, T0, Out, P, P) :- pc(T0, Set, Out).
pc([], _, []).
pc([C|Cs], Set, Out) :-
    (   memberchk(C, Set) -> protect_value([C], K), append(K, Out1, Out) ; Out = [C|Out1] ), pc(Cs, Set, Out1).

protect_ambiguous_dates(T0, Out, P, P) :-
    re_sub("\\b(?:0?[1-9]|1[0-2])[./-](?:0?[1-9]|1[0-2])[./-](?:\\d{2}|\\d{4})\\b", T0, pr_whole, Out).

pr_num(M, I, N) :- m_cap(M, I, D), digits_value(D, N).

protect_opaque_markup(Order, Validate, T0, Out, state) :-
    protect_reset,
    ( contains(T0, ".:") -> re_sub("\\.(?::\\d+(?:(?:-|–|—)\\d+)?)+(?=\\s|$)", T0, pr_dot, T1) ; T1 = T0 ),
    protect_balanced(T1, "{\\displaystyle", T2),
    protect_ipa(T2, T3),
    re_sub_flags("(<!--[\\s\\S]*?-->|```[\\s\\S]*?```|~~~[\\s\\S]*?~~~|``(?:[^`\\r\\n]|`(?!`))*``|`[^`\\r\\n]*`|<(code|pre)\\b[^>]*>[\\s\\S]*?</\\2\\s*>|</?[A-Za-z][A-Za-z0-9:_-]*(?:\\s+[^<>]*?)?\\s*/?>|<![A-Za-z][^<>]*>|&(?:#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]+);)", [i], T3, pr_whole, T4),
    protect_markdown_destinations(T4, T5),
    re_sub_flags("(^|\\n)([ \\t]{0,3}\\[[^\\]:\\r\\n]+\\]:[ \\t]*)(\\S+)", [i], T5, pr_md_ref, T6),
    re_sub("(^|[^A-Za-z\\d])([+\\-]?\\d+(?:[.,]\\d+)?[eE][+\\-]?)(?![+\\-]?\\d)", T6, pr_malformed_sci, T7),
    re_sub_flags("\\bISBN(?:-1[03])?\\s*[:№#]?\\s*((?:97[89][ -]?)?[0-9Xx](?:[ -]?[0-9Xx]){8,12})\\b", [i], T7, pr_isbn, T8),
    re_sub_flags("\\b((?:SHA-?(?:1|224|256|384|512)|SHA3-?(?:256|512)|BLAKE2[bs]|MD5))\\s*[:=]?\\s*([0-9A-Fa-f]{1,128})\\b", [i], T8, pr_hash, T9),
    re_sub_flags("\\bP(?=\\d|T(?:\\d|[.,]\\d))[0-9YMWDTHS.,]+\\b", [i], T9, pr_duration, T10),
    ( memberchk(':', T10) -> normalize_biblical_references(T10, T11) ; T11 = T10 ),
    re_sub("(^|[^\\d:])(\\d{1,3}):(\\d{2})(?::(\\d{2}))?(?![\\d:])", T11, pr_invalid_clock, T12),
    re_sub_flags("(\\d{1,2}):([0-5]\\d)(?::([0-5]\\d))?\\s*(?:UTC|GMT)\\s*([+-])(\\d{1,2})(?::?(\\d{2}))?", [i], T12, pr_zoned_clock, T13),
    re_sub_flags("\\b(?:UTC|GMT)\\s*[+-](\\d{2}):?(\\d{2})\\b", [i], T13, pr_offset, T14),
    re_sub("\\b\\d{1,2}:[0-5]\\d(?::[0-5]\\d)?\\s+[+-](\\d{2}):(\\d{2})(?!\\d)", T14, pr_offset, T15),
    re_sub("(^|[^\\d.])(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})(?:/(\\d{1,3}))?(?::(\\d{1,6}))?(?![\\d.])", T15, pr_ipv4, T16),
    re_sub("(^|[^0-9A-Fa-f:])(\\[[0-9A-Fa-f:]+\\]):(\\d{1,6})(?!\\d)", T16, pr_ipv6_port, T17),
    re_sub("(^|[^0-9A-Fa-f:])((?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}/(\\d{1,3}))(?![0-9A-Fa-f:/])", T17, pr_ipv6_prefix, T18),
    re_sub_flags("\\bgeo\\s*:\\s*([+\\-]?\\d{1,3}(?:\\.\\d+)?)\\s*[,;]\\s*([+\\-]?\\d{1,3}(?:\\.\\d+)?)(?:\\s*[,;]\\s*[+\\-]?\\d+(?:\\.\\d+)?)?", [i], T18, pr_geo, T19),
    re_sub_flags("(?:lat(?:itude)?|широта)\\s*[:=]\\s*([+\\-]?\\d{1,3}(?:[.,]\\d+)?)\\s*[,; ]+\\s*(?:lon(?:gitude)?|довгота)\\s*[:=]\\s*([+\\-]?\\d{1,3}(?:[.,]\\d+)?)", [i], T19, pr_geo, T20),
    re_sub_flags("(\\d{1,3})\\s*°\\s*(?:(\\d{1,2})([.,]\\d+)?\\s*(?:′|')\\s*)?(?:(\\d{1,2})\\s*(?:″|\")\\s*)?([NSEW])", [i], T20, pr_dms, T21),
    (   Validate == true
    ->  re_sub("(^|[^\\d./-])(\\d{1,2})[./-](\\d{1,2})[./-](\\d{2}|\\d{4})(?!\\d)(?![./-]\\d)(?!x\\d)(?!X\\d)(?!х\\d)(?!Х\\d)(?!×\\d)", T21, pr_local_date(Order), T22),
        re_sub("\\b(\\d{4})-(\\d{2})-(\\d{2})\\b", T22, pr_iso_date, T23),
        re_sub_flags("\\b(\\d{4})-W(\\d{2})(?:-(\\d))?\\b", [i], T23, pr_iso_week, T24),
        re_sub("\\b(\\d{4})-(\\d{3})\\b", T24, pr_iso_ordinal, T25)
    ;   T25 = T21
    ),
    re_sub("(\\b\\d{1,2}:[0-5]\\d(?::[0-5]\\d)?\\s+)([A-Za-z_+-]+/[A-Za-z0-9_+/-]+)\\b", T25, pr_iana, Out).

pr_dot(_, ".").
pr_md_ref(M, R) :- m_cap(M, 1, A), m_cap(M, 2, B), m_cap(M, 3, V), protect_value(V, K), cat([A, B, K], R).

pr_malformed_sci(M, R) :-
    m_cap(M, 2, V),
    (   re_test("^802\\.\\d{1,2}[eE]$", V) -> m_whole(M, R)
    ;   m_cap(M, 1, A), protect_value(V, K), append(A, K, R)
    ).

pr_isbn(M, R) :- m_cap(M, 1, V), ( valid_isbn(V) -> m_whole(M, R) ; pr_whole(M, R) ).
valid_isbn(V) :-
    include(alnum, V, C0), maplist(upper_char, C0, C), length(C, L),
    (   L =:= 10 -> isbn10_sum(C, 10, 0, S), S mod 11 =:= 0
    ;   L =:= 13, forall(member(D, C), digit(D)), ( C = ['9', '7', '8'|_] ; C = ['9', '7', '9'|_] ),
        isbn13_sum(C, 0, 0, S), S mod 10 =:= 0
    ).
alnum(C) :- ( digit(C) ; latin(C) ), !.
isbn10_sum([], _, S, S).
isbn10_sum([C|Cs], W, S0, S) :-
    ( digit(C) -> number_chars(D, [C]) ; C == 'X', W =:= 1 -> D = 10 ),
    S1 is S0 + W * D, W1 is W - 1, isbn10_sum(Cs, W1, S1, S).
isbn13_sum([], _, S, S).
isbn13_sum([C|Cs], I, S0, S) :- number_chars(D, [C]), ( I mod 2 =:= 0 -> F = 1 ; F = 3 ), S1 is S0 + D*F, I1 is I + 1, isbn13_sum(Cs, I1, S1, S).

pr_hash(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, V),
    (   include(alnum, A, A1), maplist(upper_char, A1, AU), hash_len(AU, L), length(V, L) -> m_whole(M, R)
    ;   pr_whole(M, R)
    ).
hash_len("MD5", 32). hash_len("SHA1", 40). hash_len("SHA224", 56). hash_len("SHA256", 64).
hash_len("SHA384", 96). hash_len("SHA512", 128). hash_len("SHA3256", 64). hash_len("SHA3512", 128).
hash_len("BLAKE2S", 64). hash_len("BLAKE2B", 128).

pr_duration(M, R) :-
    m_whole(M, T),
    (   re_compile("^P(?:(\\d+(?:[.,]\\d+)?)Y)?(?:(\\d+(?:[.,]\\d+)?)M)?(?:(\\d+(?:[.,]\\d+)?)W)?(?:(\\d+(?:[.,]\\d+)?)D)?(?:T(?:(\\d+(?:[.,]\\d+)?)H)?(?:(\\d+(?:[.,]\\d+)?)M)?(?:(\\d+(?:[.,]\\d+)?)S)?)?$", [i], Re),
        re_match_at(Re, z([], T), _, Caps), member(N-_, Caps), N > 0, \+ ( last(T, L), ( L == 'T' ; L == t ) )
    ->  R = T
    ;   protect_value(T, R)
    ).

pr_invalid_clock(M, R) :-
    pr_num(M, 2, H), pr_num(M, 3, Mi), ( m_matched(M, 4) -> pr_num(M, 4, S) ; S = none ),
    (   ( H > 24 ; H =:= 24, ( Mi =\= 0 ; S \== none, S =\= 0 ) ; Mi > 59 ; S \== none, S > 59 )
    ->  m_cap(M, 2, HT), m_cap(M, 3, MT),
        ( S == none -> cat([HT, ":", MT], V) ; m_cap(M, 4, ST), cat([HT, ":", MT, ":", ST], V) ),
        m_cap(M, 1, A), protect_value(V, K), append(A, K, R)
    ;   m_whole(M, R)
    ).

pr_zoned_clock(M, R) :-
    pr_num(M, 5, H), ( m_matched(M, 6) -> pr_num(M, 6, Mi) ; Mi = 0 ),
    ( ( H > 14 ; Mi > 59 ; H =:= 14, Mi =\= 0 ) -> pr_whole(M, R) ; m_whole(M, R) ).
pr_offset(M, R) :-
    pr_num(M, 1, H), pr_num(M, 2, Mi),
    ( ( H > 14 ; Mi > 59 ; H =:= 14, Mi =\= 0 ) -> pr_whole(M, R) ; m_whole(M, R) ).

pr_ipv4(M, R) :-
    (   ( between(2, 5, I), pr_num(M, I, V), V > 255 ; m_matched(M, 6), pr_num(M, 6, P), P > 32 ; m_matched(M, 7), pr_num(M, 7, Q), Q > 65535 )
    ->  pr_cap1_rest(M, R)
    ;   m_whole(M, R)
    ).
pr_ipv6_port(M, R) :-
    pr_num(M, 3, P),
    (   P > 65535 -> m_cap(M, 1, A), m_cap(M, 2, B), m_cap(M, 3, C), cat([B, ":", C], V), protect_value(V, K), append(A, K, R)
    ;   m_whole(M, R)
    ).
pr_ipv6_prefix(M, R) :-
    pr_num(M, 3, P), ( P > 128 -> m_cap(M, 1, A), m_cap(M, 2, V), protect_value(V, K), append(A, K, R) ; m_whole(M, R) ).

coord_abs(T, V) :- ( T = [S|R], memberchk(S, "+-") -> true ; R = T ), replace_all(",", ".", R, R1), catch(number_chars(V0, R1), _, fail), V is abs(V0).
pr_geo(M, R) :-
    m_cap(M, 1, A), m_cap(M, 2, B),
    ( coord_abs(A, LA), coord_abs(B, LO), LA =< 90, LO =< 180 -> m_whole(M, R) ; pr_whole(M, R) ).

pr_dms(M, R) :-
    m_cap(M, 5, Mk), lower(Mk, L), ( ( L == "n" ; L == "s" ) -> Lim = 90 ; Lim = 180 ),
    pr_num(M, 1, D), ( m_matched(M, 2) -> pr_num(M, 2, Mi) ; Mi = 0 ),
    ( m_matched(M, 3), m_cap(M, 3, F), member(C, F), \+ memberchk(C, ".,0") -> FM = true ; FM = false ),
    ( m_matched(M, 4) -> pr_num(M, 4, S) ; S = 0 ),
    (   ( D > Lim ; Mi > 59 ; S > 59 ; D =:= Lim, ( Mi =\= 0 ; FM == true ; S =\= 0 ) ) -> pr_whole(M, R)
    ;   m_whole(M, R)
    ).

pr_local_date(Order, M, R) :-
    m_before(M, B), m_cap(M, 1, A), reverse(B, BF), append(BF, A, Prefix),
    (   classification_label(Prefix) -> m_whole(M, R)
    ;   pr_num(M, 2, F), pr_num(M, 3, S), m_cap(M, 4, YT), digits_value(YT, Y0), length(YT, YL),
        ( YL =:= 2 -> ( Y0 < 50 -> Y is 2000 + Y0 ; Y is 1900 + Y0 ) ; Y = Y0 ),
        m_whole(M, W),
        (   ( Order == month_day_year
            ; F =< 12, S > 12, ( Order == preserve_ambiguous ; Order == day_month_year, memberchk(('/'), W) ) )
        ->  D = S, Mo = F ; D = F, Mo = S
        ),
        ( valid_date(D, Mo, Y) -> R = W ; pr_cap1_rest(M, R) )
    ).

classification_label(Prefix) :-
    length(Prefix, L), ( L > 96 -> Drop is L - 96, length(D0, Drop), append(D0, Tail, Prefix) ; Tail = Prefix ),
    lower(Tail, Low0), reverse(Low0, R0), cl_drop(R0, R1), reverse(R1, Low),
    (   append(_, "наук:", Low), contains(Low, "дис") -> true
    ;   member(Lab, ["спеціальністю", "спеціальностями", "спеціальностей", "спеціальності",
                     "спеціальність", "напряму", "код", "шифр"]), append(_, Lab, Low) -> true
    ).
cl_drop([C|Cs], R) :- space_char(C), !, cl_drop(Cs, R).
cl_drop(Cs, Cs).

pr_iso_date(M, R) :- pr_num(M, 1, Y), pr_num(M, 2, Mo), pr_num(M, 3, D), ( valid_date(D, Mo, Y) -> m_whole(M, R) ; pr_whole(M, R) ).
pr_iso_week(M, R) :-
    pr_num(M, 1, Y), pr_num(M, 2, W),
    (   iso_week_ok(Y, W), ( m_matched(M, 3) -> pr_num(M, 3, D), D >= 1, D =< 7 ; true ) -> m_whole(M, R) ; pr_whole(M, R) ).
iso_week_ok(Y, W) :-
    W >= 1, W =< 53,
    (   W =< 52 -> true
    ;   P is Y - 1, J is (P + P // 4 - P // 100 + P // 400 + 1) mod 7,
        ( J =:= 4 -> true ; J =:= 3, Y mod 4 =:= 0, ( Y mod 100 =\= 0 -> true ; Y mod 400 =:= 0 ) )
    ).
pr_iso_ordinal(M, R) :-
    pr_num(M, 1, Y), pr_num(M, 2, D), ( Y mod 4 =:= 0, ( Y mod 100 =\= 0 ; Y mod 400 =:= 0 ) -> Max = 366 ; Max = 365 ),
    ( D >= 1, D =< Max -> m_whole(M, R) ; pr_whole(M, R) ).

pr_iana(M, R) :-
    m_cap(M, 2, Z), lower(Z, L),
    (   memberchk(L, ["europe/kyiv", "europe/london", "europe/warsaw", "america/new_york",
                      "america/los_angeles", "asia/tokyo"]) -> m_whole(M, R)
    ;   m_cap(M, 1, A), protect_value(Z, K), append(A, K, R)
    ).

% ---------------------------------------------------------------------------
% Balanced {\displaystyle ...}, IPA brackets, Markdown destinations
% ---------------------------------------------------------------------------

protect_balanced(T, Opener, Out) :-
    (   append(Pre, Rest, T), append(Opener, _, Rest), balanced_end(Rest, 0, false, Group, After)
    ->  protect_value(Group, K), protect_balanced(After, Opener, Out1), append([Pre, K, Out1], Out)
    ;   Out = T
    ).
balanced_end([C|Cs], D0, Esc, [C|G], After) :-
    (   Esc == true -> balanced_end(Cs, D0, false, G, After)
    ;   C == ('\\') -> balanced_end(Cs, D0, true, G, After)
    ;   C == '{' -> D1 is D0 + 1, balanced_end(Cs, D1, false, G, After)
    ;   C == '}' -> D1 is D0 - 1, ( D1 =:= 0 -> G = [], After = Cs ; balanced_end(Cs, D1, false, G, After) )
    ;   balanced_end(Cs, D0, false, G, After)
    ).

protect_ipa(T, Out) :-
    (   append(Pre, ['['|Rest], T), \+ memberchk('[', Pre),
        append(Body, [']'|After], Rest), \+ memberchk(']', Body),
        \+ memberchk('\r', Body), \+ memberchk('\n', Body)
    ->  (   member(C, Body), char_code(C, X), ( X >= 0x250, X =< 0x2FF ; X >= 0x1D00, X =< 0x1D7F )
        ->  append(["[", Body, "]"], G), protect_value(G, K), Mid = K
        ;   append(["[", Body, "]"], Mid)
        ),
        protect_ipa(After, Out1), append([Pre, Mid, Out1], Out)
    ;   Out = T
    ).

protect_markdown_destinations(T, Out) :-
    (   append(Pre, [']', '('|Rest], T), md_dest(Rest, 1, false, Dest, After)
    ->  protect_value(Dest, K), protect_markdown_destinations(After, Out1),
        append([Pre, "](", K, ")", Out1], Out)
    ;   Out = T
    ).
md_dest([C|Cs], D0, Esc, Dest, After) :-
    C \== '\n', C \== '\r',
    (   Esc == true -> Dest = [C|D], md_dest(Cs, D0, false, D, After)
    ;   C == ('\\') -> Dest = [C|D], md_dest(Cs, D0, true, D, After)
    ;   C == '(' -> D1 is D0 + 1, Dest = [C|D], md_dest(Cs, D1, false, D, After)
    ;   C == ')' -> D1 is D0 - 1, ( D1 =:= 0 -> Dest = [], After = Cs ; Dest = [C|D], md_dest(Cs, D1, false, D, After) )
    ;   Dest = [C|D], md_dest(Cs, D0, false, D, After)
    ).
