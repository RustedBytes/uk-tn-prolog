%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(alphanumeric, [ normalize_english/4, normalize_technical_alphanumeric/2,
                          normalize_cyrillic_alphanumeric/2, english_reading/2 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/lexicon').
:- use_module('../lib/readers').
:- use_module(structural).
:- use_module(asr).
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of passes/alphanumeric.rs: English and brand words (Google -> гугл),
    Latin acronyms spelled out, mixed tokens (5G, x86, A320), and Cyrillic
    alphanumeric codes (АА1234). */

%  english_reading(+LowerLatin, -Cyrillic): brands first, then English words.
english_reading(L, R) :- ( brand(L, R0) -> R = R0 ; english_word(L, R0) -> R = R0 ).

vocab_reading(Opts, L, R) :- opt(Opts, vocabulary, V), memberchk(L-R, V), !.

normalize_english(Opts, Tol, T0, Out) :-
    re_sub("\\b[A-Za-z][A-Za-z'’-]*\\b", T0, en_word(Opts, Tol), T1),
    re_sub("\\b[A-Z]+\\b", T1, en_acronym(Opts), Out).

en_word(Opts, Tol, M, R) :-
    m_whole(M, W), lower(W, L),
    (   vocab_reading(Opts, L, R0) -> R = R0
    ;   english_reading(L, R0) -> R = R0
    ;   Tol == asr, asr_resolve_english(L, R0, _) -> R = R0
    ;   R = W
    ).
english_pair(K, V) :- brand(K, V).
english_pair(K, V) :- english_word(K, V), \+ brand(K, _).

en_acronym(Opts, M, R) :-
    m_whole(M, W), lower(W, L),
    (   ( vocab_reading(Opts, L, _) ; english_reading(L, _) ) -> R = W
    ;   spell_latin_run(L, R)
    ).

spell_latin_run(Run, Out) :-
    findall(N, (member(C, Run), upper_char(C, U), latin_letter_name(U, N)), Ns), unwords(Ns, Out).

read_ascii_digit_run(Run, Out) :- ( Run = ['0', _|_] -> dbd(Run, Out) ; nw_digits(Run, Out) ).

normalize_technical_alphanumeric(T0, Out) :-
    re_sub_flags("\\bIPv([46])\\b", [i], T0, ta_ip, T1),
    re_sub("\\b(\\d+)G\\b", T1, ta_gen, T2),
    re_sub("\\b(\\d+)D\\b", T2, ta_dim, T3),
    re_sub_flags("\\bx(86|64)\\b", [i], T3, ta_x86, T4),
    re_sub_flags("\\b(\\d+)(?:st|nd|rd|th)\\b", [i], T4, ta_ordinal, T5),
    re_sub("\\b[A-Za-z0-9]+\\b", T5, ta_mixed, Out).

ta_ip(M, R) :- m_cap(M, 1, D), read_ascii_digit_run(D, W), append("ай пі версії ", W, R).
ta_gen(M, R) :- m_cap(M, 1, D), read_ascii_digit_run(D, W), append(W, " джі", R).
ta_dim(M, R) :- m_cap(M, 1, D), read_ascii_digit_run(D, W), append(W, " ді", R).
ta_x86(M, R) :- m_cap(M, 1, D), read_ascii_digit_run(D, W), append("ікс ", W, R).
%  The crate passes the unknown form "nom", which leaves the stem as is.
ta_ordinal(M, R) :- m_cap(M, 1, D), ( digits_value(D, N) -> ow(N, nom_m, R) ; m_whole(M, R) ).

ta_mixed(M, R) :-
    m_whole(M, T),
    (   member(C, T), latin(C), member(D, T), digit(D)
    ->  runs(T, Rs), maplist(ta_run, Rs, Ps), unwords(Ps, R)
    ;   R = T
    ).
runs([], []).
runs([C|Cs], [[C|Run]|Rs]) :- ( digit(C) -> K = d ; K = l ), same_kind(Cs, K, Run, Rest), runs(Rest, Rs).
same_kind([C|Cs], K, [C|R], Rest) :- ( digit(C) -> K == d ; K == l ), !, same_kind(Cs, K, R, Rest).
same_kind(Rest, _, [], Rest).
ta_run(Run, W) :-
    (   Run = [C|_], digit(C) -> read_ascii_digit_run(Run, W)
    ;   forall(member(C, Run), latin_upper(C)) -> spell_latin_run(Run, W)
    ;   W = Run
    ).

% ---------------------------------------------------------------------------
% Cyrillic alphanumeric codes: "АА1234" -> "а а один два три чотири"
% ---------------------------------------------------------------------------

ca_token_char(C) :- ( is_uk_letter(C) -> true ; digit(C) -> true ; memberchk(C, "-/–—") ).
ca_sep(C) :- memberchk(C, "-/–—").

normalize_cyrillic_alphanumeric(T, Out) :- ca_scan(T, Out).

ca_scan([], []).
ca_scan([C|Cs], Out) :-
    (   ca_token_char(C), \+ ca_sep(C)
    ->  ca_take([C|Cs], Tok0, Rest0),
        ca_trim_seps(Tok0, Tok, Trailing), append(Trailing, Rest0, Rest),
        (   ca_qualifies(Tok) -> ca_read(Tok, W), append(W, Out1, Out) ; append(Tok, Out1, Out) ),
        ca_scan(Rest, Out1)
    ;   Out = [C|Out1], ca_scan(Cs, Out1)
    ).
ca_take([C|Cs], [C|T], R) :- ca_token_char(C), !, ca_take(Cs, T, R).
ca_take(R, [], R).
ca_trim_seps(Tok, Core, Trailing) :-
    reverse(Tok, R), ca_drop_seps(R, R1, Dropped), reverse(R1, Core), reverse(Dropped, Trailing).
ca_drop_seps([C|Cs], R, [C|D]) :- ca_sep(C), !, ca_drop_seps(Cs, R, D).
ca_drop_seps(R, R, []).

ca_qualifies(Tok) :-
    member(D, Tok), digit(D), !,
    member(U, Tok), is_uk_letter(U), !,
    ( member(X, Tok), upper_uk(X) -> true ; ca_has_dim(Tok) ).
ca_has_dim(Tok) :- append(_, [A, 'х', B|_], Tok), digit(A), digit(B), !.

ca_read(Tok, Out) :- ca_parts(Tok, none, Ps), unwords(Ps, Out).
ca_parts([], _, []).
ca_parts([C|Cs], Prev, Ps) :-
    (   digit(C) -> ca_digits([C|Cs], Ds, R), read_identifier_number(Ds, W), last(Ds, L), Ps = [W|P1], ca_parts(R, L, P1)
    ;   memberchk(C, "-–—") -> Ps = ["дефіс"|P1], ca_parts(Cs, C, P1)
    ;   C == ('/') -> Ps = ["слеш"|P1], ca_parts(Cs, C, P1)
    ;   C == 'х', Prev \== none, digit(Prev), Cs = [N|_], digit(N) -> Ps = ["помножити на"|P1], ca_parts(Cs, C, P1)
    ;   ca_letters([C|Cs], Prev, Ls, R), last(Ls, L), spell_identifier_letters(Ls, W), Ps = [W|P1], ca_parts(R, L, P1)
    ).
ca_digits([C|Cs], [C|Ds], R) :- digit(C), !, ca_digits(Cs, Ds, R).
ca_digits(R, [], R).
ca_letters([C|Cs], Prev, [C|Ls], R) :-
    is_uk_letter(C), \+ ( C == 'х', digit(Prev), Cs = [N|_], digit(N) ), !, ca_letters(Cs, C, Ls, R).
ca_letters(R, _, [], R).
