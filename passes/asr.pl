%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(asr, [ canonical_key/2, damerau/4, best_fuzzy_match/3, asr_resolve/4, asr_resolve_english/3,
                 canonicalize_asr/3 ]).
:- use_module('../lib/chars').
:- use_module('../lib/regex').
:- use_module('../lib/util').
:- use_module('../lib/lexicon').
:- use_module('../lib/readers').
:- set_prolog_flag(double_quotes, chars).
%% END SWI HEADER
/*  Port of fuzzy_match.rs and canonicalize_asr(): tolerate ASR-distorted
    input by folding tokens to a phonetic key, then (for the caller's own
    vocabulary only) a bounded Damerau-Levenshtein match. Ties are never
    resolved by guessing. */

%  canonical_key(+Token, -Key): drop separators and soft signs, fold the
%  vowel and consonant confusions a recognizer makes, collapse doublings.
canonical_key(T, K) :- ck(T, ' ', K).
ck([], _, []).
ck([C|Cs], Prev, K) :-
    (   memberchk(C, " \t-‑–—'’`ʼ") -> ck(Cs, Prev, K)
    ;   lower_char(C, L), ck_fold(L, F),
        (   F == drop -> ck(Cs, Prev, K)
        ;   F == Prev -> ck(Cs, Prev, K)
        ;   K = [F|K1], ck(Cs, F, K1)
        )
    ).
ck_fold(C, F) :-
    (   memberchk(C, "іїы") -> F = 'и'
    ;   memberchk(C, "єэ") -> F = 'е'
    ;   memberchk(C, "яо") -> F = 'а'
    ;   C == 'ю' -> F = 'у'
    ;   C == 'ґ' -> F = 'г'
    ;   C == 'ё' -> F = 'о'
    ;   memberchk(C, "ьъ") -> F = drop
    ;   upper_char(C, _), char_code(C, X), X >= 0x410, X =< 0x42F -> lower_char(C, F)
    ;   F = C
    ).

budget(Len, B) :- ( Len =< 4 -> B = 1 ; B = 2 ).

%  damerau(+A, +B, +Max, -D): optimal string alignment distance, capped at Max+1.
damerau(A, B, Max, D) :-
    length(A, N), length(B, M),
    (   abs(N - M) > Max -> D is Max + 1
    ;   numlist0(M, Row0), dl_rows(A, 1, B, Row0, none, [], Max, D0),
        ( D0 > Max -> D is Max + 1 ; D = D0 )
    ).
numlist0(M, L) :- numlist(0, M, L).

%  Rows are lists of costs; PrevA is the previous character of A. Rows are
%  walked in step with the row above (no indexing), so a row is O(|B|).
dl_rows([], _, _, Row, _, _, _, D) :- last(Row, D).
dl_rows([X|Xs], I, B, Prev, PrevA, PrevPrev, Max, D) :-
    dl_row(B, X, PrevA, Prev, PrevPrev, I, none, 1, I, Row, RowMin0),
    Curr = [I|Row], RowMin is min(I, RowMin0),
    (   RowMin > Max -> D is Max + 1
    ;   I1 is I + 1, dl_rows(Xs, I1, B, Curr, X, Prev, Max, D)
    ).

%  dl_row(B, Ai, Ai-1, PrevRowFromJ-1, PrevPrevRowFromJ-2, I, Bj-1, J, Left, Row, Min)
%  PrevRowFromJ-1 starts at column J-1 (diagonal, then up); PrevPrev starts at
%  column J-2 once J >= 2.
dl_row([], _, _, _, _, _, _, _, _, [], 1000000).
dl_row([Y|Ys], X, PX, [Diag, Up|PrevT], PP, I, PY, J, Left, [Best|Row], Min) :-
    ( X == Y -> Cost = 0 ; Cost = 1 ),
    B0 is min(min(Up + 1, Left + 1), Diag + Cost),
    (   J >= 2, PP = [T|_], I > 1, X == PY, PX == Y
    ->  Best is min(B0, T + 1)
    ;   Best = B0
    ),
    ( J >= 2, PP = [_|PP1] -> true ; PP1 = PP ),
    J1 is J + 1,
    dl_row(Ys, X, PX, [Up|PrevT], PP1, I, Y, J1, Best, Row, Min0),
    Min is min(Best, Min0).

%  best_fuzzy_match(+Needle, +Candidates, -Best): unique closest within budget.
best_fuzzy_match(Needle, Cands, Best) :-
    length(Needle, L), budget(L, Max),
    findall(D-C, (member(C, Cands), damerau(Needle, C, Max, D), D =< Max), Ds),
    Ds \== [],
    (   memberchk(0-C0, Ds) -> Best = C0
    ;   msort(Ds, [D1-C1|Rest]), \+ memberchk(D1-_, Rest) -> Best = C1
    ).

%  asr_resolve(+Token, +Pairs(Key-Reading), -Reading, -Kind): exact, canonical, fuzzy.
asr_resolve(Tok, Pairs, Reading, Kind) :-
    lower(Tok, L),
    (   memberchk(L-R0, Pairs) -> Reading = R0, Kind = exact
    ;   canonical_key(Tok, NK),
        findall(CK-R, (member(K-R, Pairs), canonical_key(K, CK)), Canon),
        findall(R, member(NK-R, Canon), Hits),
        (   Hits = [R1] -> Reading = R1, Kind = canonical
        ;   Hits = [_, _|_] -> fail
        ;   findall(CK, member(CK-_, Canon), Keys), best_fuzzy_match(NK, Keys, Hit),
            memberchk(Hit-R2, Canon), Reading = R2, Kind = fuzzy
        )
    ).

%  asr_resolve_english(+Token, -Reading, -Kind): asr_resolve/4 against the
%  brand and English-word readings (brands first), with the canonical keys
%  computed once: en_exact(TokenAtom, Reading), en_canon(KeyAtom, Reading)
%  and en_key(Length, Key).
:- dynamic(en_ix_built/0).
:- dynamic(en_exact/2).
:- dynamic(en_canon/2).
:- dynamic(en_key/2).
en_ensure_ix :-
    (   en_ix_built -> true
    ;   findall(K-R, ( brand(K, R) ; english_word(K, R), \+ brand(K, _) ), Ps),
        forall(member(K-R, Ps), ( atom_chars(KA, K), assertz(en_exact(KA, R)) )),
        findall(CK-R, ( member(K-R, Ps), canonical_key(K, CK) ), Canon),
        forall(member(CK-R, Canon), ( atom_chars(CA, CK), assertz(en_canon(CA, R)) )),
        forall(member(CK-_, Canon), ( length(CK, L), assertz(en_key(L, CK)) )),
        assertz(en_ix_built)
    ).

asr_resolve_english(Tok, Reading, Kind) :-
    en_ensure_ix,
    lower(Tok, L), atom_chars(LA, L),
    (   en_exact(LA, R0) -> Reading = R0, Kind = exact
    ;   canonical_key(Tok, NK), atom_chars(NA, NK),
        findall(R, en_canon(NA, R), Hits),
        (   Hits = [R1] -> Reading = R1, Kind = canonical
        ;   Hits = [_, _|_] -> fail
        ;   length(NK, NL), budget(NL, Max), Lo is NL - Max, Hi is NL + Max,
            findall(CK, ( between(Lo, Hi, KL), en_key(KL, CK) ), Keys),   % others are too far
            best_fuzzy_match(NK, Keys, Hit),
            atom_chars(HA, Hit), en_canon(HA, R2), !, Reading = R2, Kind = fuzzy
        )
    ).

% ---------------------------------------------------------------------------
% canonicalize_asr: per-token repair against closed target sets
% ---------------------------------------------------------------------------

:- dynamic(asr_memo/3).
%  Indexes are stored in chunks: Scryer cannot assert one clause holding a
%  list of a few hundred compound terms (it runs out of registers).
am(K, G, V) :-
    (   asr_memo(K, 0, _) -> findall(C, asr_memo(K, _, C), Cs), append(Cs, V)
    ;   call(G, V), am_store(K, 0, V)
    ).
am_store(K, I, L) :-
    length(L, N),
    (   N =< 64 -> assertz(asr_memo(K, I, L))
    ;   length(H, 64), append(H, T, L), assertz(asr_memo(K, I, H)),
        I1 is I + 1, am_store(K, I1, T)
    ).

has_cyr(S) :- member(C, S), uk_letter(C), !.

%  Unique key -> surface maps; colliding keys are dropped.
unique_index(Surfaces, Index) :-
    findall(K-S, (member(S, Surfaces), canonical_key(S, K)), KS0),
    msort(KS0, KS), group_keys(KS, Index).
group_keys([], []).
group_keys([K-S|T], Out) :-
    take_same(K, T, Ss, Rest), sort([S|Ss], U),
    ( U = [Only] -> Out = [K-Only|Out1] ; Out = Out1 ),
    group_keys(Rest, Out1).
take_same(K, [K2-S|T], [S|Ss], R) :- K2 == K, !, take_same(K, T, Ss, R).
take_same(_, R, [], R).

asr_targets(I) :- am(targets, mk_targets, I).
mk_targets(I) :-
    findall(S, ( ( brand(_, S) ; english_word(_, S) ; acronym(S, _) ), length(S, L), L >= 3, has_cyr(S) ), Ss0),
    sort(Ss0, Ss), unique_index(Ss, I).

asr_spelled_acronyms(I) :- am(spelled, mk_spelled, I).
mk_spelled(I) :-
    findall(K-A, ( acronym(A, _), maplist(uk_name, A, Ns), append(Ns, Sp), length(Sp, L), L >= 4,
                   canonical_key(Sp, K) ), KA0),
    msort(KA0, KA), group_keys(KA, I).
uk_name(C, N) :- uk_letter_name0(C, N).
uk_letter_name0(C, N) :- spell_identifier_letters([C], N), N \== [].

multiword_builtins(I) :- am(multi, mk_multi, I).
mk_multi(I) :- asr_targets(T), findall(K-S, (member(K-S, T), member(C, S), memberchk(C, " -‑–—")), I).

canonicalize_asr(Opts, T0, Out) :-
    opt(Opts, asr_vocabulary, UV0), ( UV0 = [] -> UV = [] ; UV = UV0 ),
    findall(W, (member(W, UV), length(W, L), L >= 3, has_cyr(W)), UW), unique_index(UW, UserIndex),
    join_multiword_targets(UV, T0, T1),
    re_sub("[А-Яа-яЄєІіЇїҐґ][А-Яа-яЄєІіЇїҐґ'’`-]*", T1, asr_token(UV, UserIndex), Out).

%  The target and spelled-acronym indexes as facts keyed by atoms
%  (asr_ts(Surface), asr_tk(Key, Surface), asr_sk(Key, Acronym)): one indexed
%  lookup per token instead of a scan of the whole list.
:- dynamic(asr_ix_built/0).
:- dynamic(asr_ts/1).
:- dynamic(asr_tk/2).
:- dynamic(asr_sk/2).
asr_ensure_ix :-
    (   asr_ix_built -> true
    ;   asr_targets(T), asr_spelled_acronyms(Sp),
        forall(member(K-S, T), ( atom_chars(KA, K), atom_chars(SA, S), assertz(asr_tk(KA, S)), assertz(asr_ts(SA)) )),
        forall(member(K-A, Sp), ( atom_chars(KA, K), assertz(asr_sk(KA, A)) )),
        assertz(asr_ix_built)
    ).

asr_token(UV, UserIndex, M, R) :-
    m_whole(M, Tok),
    asr_ensure_ix,
    atom_chars(TA, Tok),
    (   ( asr_ts(TA) ; memberchk(Tok, UV) ) -> R = Tok
    ;   lower(Tok, L), canonical_key(L, K), atom_chars(KA, K),
        (   asr_sk(KA, A) -> R = A
        ;   asr_tk(KA, S) -> R = S
        ;   UserIndex \== [], memberchk(K-W, UserIndex) -> R = W
        ;   UserIndex \== [], findall(UK, member(UK-_, UserIndex), Keys),
            best_fuzzy_match(K, Keys, Hit), memberchk(Hit-W, UserIndex), length(W, WL), WL >= 4 -> R = W
        ;   R = Tok
        )
    ).

% ---------------------------------------------------------------------------
% Rejoin split or glued multi-word targets ("вай фай" -> "вай-фай")
% ---------------------------------------------------------------------------

word_count(S, N) :- split_multi(S, Ps), exclude(==([]), Ps, Ps1), length(Ps1, N).
split_multi(S, Ps) :- sm(S, [], Ps).
sm([], Cur, [W]) :- reverse(Cur, W).
sm([C|Cs], Cur, Ps) :- ( memberchk(C, " -‑–—") -> reverse(Cur, W), Ps = [W|P1], sm(Cs, [], P1) ; sm(Cs, [C|Cur], Ps) ).

join_multiword_targets(UV, T0, Out) :-
    multiword_builtins(B),
    findall(W, (member(W, UV), member(C, W), memberchk(C, " -‑–—")), UM0), unique_index(UM0, UM),
    append(B, UM, Index),
    findall(N, (member(_-S, Index), word_count(S, N)), Ns), max_list([1|Ns], MaxW),
    (   MaxW < 2 -> Out = T0
    ;   jm_words(T0, 0, Spans), jm_scan(Spans, T0, Index, MaxW, Reps),
        ( Reps == [] -> Out = T0 ; jm_apply(T0, 0, Reps, Out) )
    ).

jm_word_char(C) :- uk_letter(C), \+ memberchk(C, "'’`ʼ-–—").

%  Word spans as Start-End character offsets.
jm_words([], _, []).
jm_words([C|Cs], I, Spans) :-
    (   jm_word_char(C) -> jm_run([C|Cs], I, E, Rest), Spans = [I-E|S1], jm_words(Rest, E, S1)
    ;   I1 is I + 1, jm_words(Cs, I1, Spans)
    ).
jm_run([C|Cs], I, E, R) :- jm_word_char(C), !, I1 is I + 1, jm_run(Cs, I1, E, R).
jm_run(R, I, I, R).

jm_slice(T, S, E, Sub) :- length(Pre, S), append(Pre, Rest, T), L is E - S, length(Sub, L), append(Sub, _, Rest).

jm_scan([], _, _, _, []).
jm_scan(Spans, T, Index, MaxW, Reps) :-
    Spans = [_|Tail],
    length(Spans, Avail), Upper is min(MaxW, Avail),
    (   between(2, Upper, K0), K is Upper + 2 - K0,         % longest window first
        length(Win, K), append(Win, Rest, Spans),
        maplist(span_key(T), Win, Keys), append(Keys, Joined),
        memberchk(Joined-Surface, Index)
    ->  Win = [S-_|_], last(Win, _-E), Reps = [r(S, E, Surface)|R1], jm_scan(Rest, T, Index, MaxW, R1)
    ;   jm_scan(Tail, T, Index, MaxW, Reps)
    ).
span_key(T, S-E, K) :- jm_slice(T, S, E, W), canonical_key(W, K).

jm_apply(T, _, [], T).
jm_apply(T, Pos, [r(S, E, Surface)|Rs], Out) :-
    Skip is S - Pos, length(Pre, Skip), append(Pre, Rest, T),
    Len is E - S, length(Old, Len), append(Old, Rest2, Rest),
    append(Pre, Surface, Head), append(Head, Out1, Out),
    jm_apply(Rest2, E, Rs, Out1).
