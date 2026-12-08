%% BEGIN SWI HEADER
:- encoding(utf8).
:- module(itn, [ itn_chars/2, itn_chars/3, itn_asr_chars/3, itn_candidates/2 ]).
:- use_module(lib/chars).
:- use_module(lib/numbers).
:- use_module(lib/lexicon).
:- use_module(lib/readers, [latin_letter_name/2, uk_letter_name/2]).
:- use_module(pipeline).
:- use_module(tn_core, [spoken//1, written//1, join/2, ord_suffix/2, month/2, roman_chars/2, hm_gen//2]).
:- set_prolog_flag(double_quotes, chars).
:- thread_local(it_tn_memo/3), thread_local(it_cands_memo/2), thread_local(it_q_memo/2),
   thread_local(it_nw_memo/2), thread_local(it_last_preset/1), thread_local(it_asr/1).   % per call / per thread
%% END SWI HEADER
/*  Inverse text normalization by analysis and synthesis.

    For every place in the spoken text the grammars below propose written
    forms (candidates): "п'ять кілограмів" -> "5 кг", "о двадцять першій
    годині" -> "о 21:00", "єдиний державний реєстр ..." -> "ЄДРПОУ". A
    candidate is accepted only if normalizing it gives back exactly the words
    it replaces, under the default or the tts_friendly preset. So the TN
    pipeline is the judge: ITN output is always text that TN reads the same
    way, and the proposal grammars can be generous.

    Fast path: take the best candidate everywhere and check the whole sentence
    with one TN call per preset. Only if that fails is each candidate checked
    on its own, longest first.

    Proposals:
      - everything tn_core's spoken//1 knows (dates, time, years, centuries,
        ordinals with their nouns, counted nouns, money in UAH, percent ...);
      - quantities: [preposition] [sign] number | decimal | fraction | digit
        string, followed by a unit, currency, finance unit, percent, degrees,
        or any word (kept as it is, so TN can check the agreement);
      - ranges "від A до B unit" and "A B unit" -> "A–B unit";
      - arithmetic "вісім плюс дев'ять дорівнює дванадцять" -> "8 + 9 = 12";
      - identifiers "849 слеш 1796 слеш 16" -> "849/1796/16", "номер" -> "№";
      - clock times with seconds, numeric dates in several shapes;
      - acronyms from their expansions, spelled Latin letters ("ай пі" -> IP);
      - ordinals with a suffix ("тисяча вісімдесят п'ята" -> "1085-а") and
        compounds ("п'ятнадцятирічний" -> "15-річний").
    A lone number word below ten with nothing after it stays a word
    ("один з нас").
*/

% ---------------------------------------------------------------------------
% Entry points
% ---------------------------------------------------------------------------

%  itn_chars(+Spoken, -Written): checked against the default and tts presets.
itn_chars(In, Out) :- itn_chars([default, tts_friendly], In, Out).

%  itn_chars(+Presets, +Spoken, -Written)
itn_chars(Presets, In, Out) :-
    it_ensure_index,
    retractall(it_tn_memo(_, _, _)), retractall(it_nw_memo(_, _)), retractall(it_cands_memo(_, _)),
    it_tokens(In, Toks),
    it_seq(Toks, Seq),
    (   \+ it_seq_has_candidate(Seq)
    ->  Out = In
    ;   it_go(fast, Presets, none, [], [], Seq, FastPieces), it_text(FastPieces, Fast),
        (   it_check_whole(Presets, Fast, In) -> Out = Fast
        ;   it_check_whole(Presets, In, In)
        ->  it_go(slow, Presets, In, [], [], Seq, Pieces), it_text(Pieces, Out)
        ;   it_go(slow, Presets, none, [], [], Seq, Pieces), it_repair(Presets, In, Pieces, Out)
        )
    ).

% ---------------------------------------------------------------------------
% ASR mode: itn_asr_chars(+Options, +Spoken, -Written)
%
% For speech recognizer output: lowercase, no punctuation, natural variants
% TN never produces. Differences from the default mode:
%   - input repair for matching: ’ ʼ ` as apostrophes, missing apostrophes
%     in number words ("пятсот", "девятнадцять"), accusative forms
%     ("тисячу", "одну");
%   - colloquial forms: "півтора", "півтори тисячі", "два з половиною",
%     "о дев'ятій тридцять", "о восьмій ранку", decimals without "і",
%     digits already in the text ("5 кілограмів");
%   - a candidate is kept if TN reads it back as the same words (as in the
%     default mode), or reads it back with only word-ending differences and
%     equal number values (lenient), or if it is a number with a unit,
%     currency, percent, a clock time after "о", or a digit string (trusted:
%     the grammar is exact about these, TN agreement is not needed);
%   - time units stay words ("40 хвилин", "2 години 30 хвилин"), dates are
%     written "1 вересня 1977 року";
%   - Options: fillers(drop) removes hesitation tokens ("е", "е-е", "м-м").
% ---------------------------------------------------------------------------

:- dynamic(it_asr/1).

itn_asr_chars(Opts, In0, Out) :-
    it_ensure_index,
    retractall(it_tn_memo(_, _, _)), retractall(it_nw_memo(_, _)), retractall(it_cands_memo(_, _)),
    retractall(it_asr(_)), assertz(it_asr(Opts)),
    (   catch(it_asr_run(Opts, In0, Out0), E, ( retractall(it_asr(_)), throw(E) ))
    ->  retractall(it_asr(_)), Out = Out0
    ;   retractall(it_asr(_)), Out = In0
    ).

it_asr_run(Opts, In0, Out) :-
    it_tokens(In0, Toks0),
    ( memberchk(fillers(drop), Opts) -> it_drop_fillers(Toks0, Toks) ; Toks = Toks0 ),
    it_seq(Toks, Seq),
    it_go(asr, [default, tts_friendly], none, [], [], Seq, Pieces),
    it_text(Pieces, Out).

it_asr_mode :- it_asr(_), !.

%  Hesitation tokens and the space after them.
it_drop_fillers([], []).
it_drop_fillers([w(W)|Ts], Out) :-
    lower(W, L), it_filler(L), !,
    ( Ts = [s([' '])|Ts1] -> true ; Ts1 = Ts ),
    it_drop_fillers(Ts1, Out).
it_drop_fillers([T|Ts], [T|Out]) :- it_drop_fillers(Ts, Out).
it_filler(L) :- memberchk(L, ["е", "ее", "еее", "е-е", "е-е-е", "м", "мм", "ммм", "м-м", "гм", "ем", "ем-м"]).

%  When TN does not leave the spoken input itself unchanged, candidates can
%  only be checked where they stand; then undo conversions from the right
%  while that brings the sentence closer to reading back, else keep them all.
it_repair(Ps, In, Pieces, Out) :-
    it_text(Pieces, Out0),
    (   it_check_whole(Ps, Out0, In) -> Out = Out0
    ;   reverse(Pieces, Rev), it_undo(Ps, In, Rev, Out1) -> Out = Out1
    ;   Out = Out0
    ).

it_undo(Ps, In, Rev, Out) :-
    append(Before, [conv(_, Spoken)|After], Rev), !,
    append(Before, [lit(Spoken)|After], Rev1),
    reverse(Rev1, Pieces1), it_text(Pieces1, Text),
    (   it_check_whole(Ps, Text, In) -> Out = Text
    ;   it_undo(Ps, In, Rev1, Out)
    ).

it_text(Pieces, Text) :- maplist(it_piece_text, Pieces, Parts), append(Parts, Text).
it_piece_text(lit(T), T).
it_piece_text(conv(T, _), T).

%  itn_candidates(+Words, -Candidates): all proposals at the start of Words
%  (lowercase char lists), best first, as Len-Written pairs. For debugging.
itn_candidates(Ls, Cs) :- it_ensure_index, it_cands(Ls, Cs).

%  The preset that confirmed the last check is tried first: text usually
%  comes in batches produced with one preset.
:- dynamic(it_last_preset/1).
it_check_whole(Presets, Written, Spoken) :-
    lower(Spoken, SL),
    (   it_last_preset(L), memberchk(L, Presets) -> Order = [L|Others], it_delete_eq(Presets, L, Others)
    ;   Order = Presets
    ),
    member(P, Order), it_tn(P, Written, Back),
    lower(Back, SL), !,
    (   it_last_preset(P) -> true ; retractall(it_last_preset(_)), assertz(it_last_preset(P)) ).

it_delete_eq([], _, []).
it_delete_eq([X|Xs], Y, Zs) :- ( X == Y -> Zs = Zs1 ; Zs = [X|Zs1] ), it_delete_eq(Xs, Y, Zs1).

%  TN results are memoized for the duration of one itn_chars/3 call.
:- dynamic(it_tn_memo/3).
:- dynamic(it_cands_memo/2).    % position (tokens left) -> candidates
it_tn(P, Written, Back) :-
    (   it_tn_memo(P, Written, B0) -> Back = B0
    ;   preset_options(P, O),
        ( catch(tn_normalize(O, Written, B0), _, fail) -> true ; B0 = [] ),
        assertz(it_tn_memo(P, Written, B0)), Back = B0
    ).

% ---------------------------------------------------------------------------
% Tokens: words (letters, apostrophes, inner hyphens) and everything else.
% Items: runs of words joined by single spaces, and the separators between.
% ---------------------------------------------------------------------------

it_tokens([], []).
it_tokens([C|Cs], [w(W)|Ts]) :-
    it_word_char(C), !,
    it_take_word(Cs, W0, Rest), W = [C|W0],
    it_tokens(Rest, Ts).
it_tokens([C|Cs], [s([C|S])|Ts]) :-
    it_take_sep(Cs, S, Rest),
    it_tokens(Rest, Ts).

it_take_word([C|Cs], [C|W], R) :- it_word_char(C), !, it_take_word(Cs, W, R).
it_take_word([H, C|Cs], [H, C|W], R) :-                  % inner hyphen or apostrophe
    it_inner(H), it_word_char(C), !, it_take_word(Cs, W, R).
it_take_word(Cs, [], Cs).

it_take_sep([C|Cs], [C|S], R) :- \+ it_word_char(C), !, it_take_sep(Cs, S, R).
it_take_sep(Cs, [], Cs).

it_word_char(C) :- letter(C), !.
it_word_char(C) :- C @>= '0', C @=< '9', it_asr_mode, !.
it_word_char(C) :- memberchk(C, "'ʼ’").
it_inner('-').

%  The text as a sequence of w(Original, Lowercase) and sep(Chars).
it_seq([], []).
it_seq([w(W)|Ts], [w(W, L)|Ss]) :- lower(W, L0), it_asr_fix(L0, L), it_seq(Ts, Ss).
it_seq([s(S)|Ts], [sep(S)|Ss]) :- it_seq(Ts, Ss).

%  ASR repairs for matching (the output keeps the original spelling of
%  anything not converted): apostrophe variants, missing apostrophes in
%  "п'ят-" and "дев'ят-" number words.
it_asr_fix(L0, L) :-
    (   it_asr_mode
    ->  maplist(it_apos, L0, L1),
        (   \+ memberchk('\'', L1), \+ it_number_word(L1), it_apos_insert(L1, L2), it_number_word(L2)
        ->  L = L2
        ;   L = L1
        )
    ;   L = L0
    ).
%  "пятсот", "девяносто", "шістьдесят": the apostrophe a recognizer left out.
it_apos_insert([C, V|R], [C, '\'', V|R]) :- memberchk(C, "бпвмфр"), memberchk(V, "яюєї").
it_apos_insert([C|R0], [C|R]) :- it_apos_insert(R0, R).
it_apos(C, A) :- ( memberchk(C, "’ʼ`′") -> A = '\'' ; A = C ).

it_seq_has_candidate(Seq) :-
    append(_, [w(O, L)|Ss], Seq), it_run_words([w(O, L)|Ss], _, Ls),
    retractall(it_q_memo(_, _)), it_cand(Ls, _, _), !.

%  The words from here on that are joined by single spaces: a candidate never
%  crosses punctuation.
it_run_words([w(O, L)|Ss], [O|Os], [L|Ls]) :-
    (   Ss = [sep([' '])|Ss1], Ss1 = [w(_, _)|_] -> it_run_words(Ss1, Os, Ls)
    ;   Os = [], Ls = []
    ).

%  Drop N words and the spaces between them.
it_drop(1, [w(_, _)|Ss], Ss) :- !.
it_drop(N, [w(_, _), sep(_)|Ss], Rest) :- N1 is N - 1, it_drop(N1, Ss, Rest).

it_seq_text(Ss, Text) :- maplist(it_seq_part, Ss, Parts), append(Parts, Text).
it_seq_part(w(O, _), O).
it_seq_part(sep(S), S).

% ---------------------------------------------------------------------------
% Rendering: fast (best candidate everywhere) or slow (each candidate checked)
% ---------------------------------------------------------------------------

%  it_go(+Mode, +Presets, +In|none, +Prev, +Left, +Seq, -Pieces)
%  Prev: previous word chunks as Written-SpokenWords, most recent first.
%  Left: the written text so far. In: the spoken sentence, when TN leaves it
%  unchanged, so that a candidate can be checked in the whole sentence.
it_go(_, _, _, _, _, [], []).
it_go(Mode, Ps, In, Prev, Left, [sep(S)|Ss], [lit(S)|Pieces]) :- !,
    append(Left, S, Left1),
    it_go(Mode, Ps, In, Prev, Left1, Ss, Pieces).
it_go(Mode, Ps, In, Prev, Left, Seq, [Piece|Pieces]) :-
    Seq = [w(O, _)|_],
    it_run_words(Seq, Os, Ls),
    length(Seq, Pos),
    (   it_cands_memo(Pos, Cands) -> true
    ;   it_cands(Ls, Cands), assertz(it_cands_memo(Pos, Cands))
    ),
    (   it_colloquial(Ls, Len, W0)
    ->  length(Span, Len), append(Span, _, Os), it_restore_case(Span, W0, W),
        join_with(" ", Span, Spoken), Piece = conv(W, Spoken)
    ;   it_choose(Mode, Ps, In, Prev, Left, Seq, Os, Cands, Len, W)
    ->  length(Span, Len), append(Span, _, Os), join_with(" ", Span, Spoken),
        Piece = conv(W, Spoken)
    ;   Len = 1, Span = [O], W = O, Piece = lit(O)
    ),
    it_drop(Len, Seq, Rest), append(Left, W, Left1),
    it_go(Mode, Ps, In, [W-Span|Prev], Left1, Rest, Pieces).

%  Colloquial clock times that TN never produces ("пів на третю" -> "2:30"),
%  so the TN check cannot confirm them; they are unambiguous, so taken as is.
it_colloquial(Ls, Len, W) :-
    ( Ls = [P|L1], memberchk(P, ["о", "об"]), append(P, " ", Pre) ; L1 = Ls, Pre = [] ),
    phrase(it_clock_variant(H, M), L1, Rest),
    it_hm(H, M, HM), append(Pre, HM, W),
    it_consumed(Ls, Rest, Len).

it_clock_variant(H, 30) --> ["пів", "на"], hour_ordinal(H1, acc_f), { it_prev_hour(H1, H) }.
it_clock_variant(H, 15) --> ["чверть", "на"], hour_ordinal(H1, acc_f), { it_prev_hour(H1, H) }.
it_clock_variant(H, 45) --> ( ["за", "чверть"] ; ["без", "чверті"] ),
    ( hour_ordinal(H1, nom_f) ; cardinal(H1, f, nom) ), { it_prev_hour(H1, H) }.
it_prev_hour(H1, H) :- H1 >= 1, H1 =< 12, ( H1 =:= 1 -> H = 12 ; H is H1 - 1 ).

it_choose(fast, _, _, Prev, _, Seq, Os, [Len-W0|_], Len, W) :-
    \+ it_mid_number(Prev, Seq),
    length(Span, Len), append(Span, _, Os), it_restore_case(Span, W0, W).
it_choose(slow, Ps, In, Prev, Left, Seq, Os, Cands, Len, W) :-
    \+ it_mid_number(Prev, Seq),
    member(Len-W0, Cands),
    length(Span, Len), append(Span, After, Os),
    it_restore_case(Span, W0, W),
    it_verify(Ps, Prev, Span, After, W),
    it_in_sentence(Ps, In, Left, W, Len, Seq), !.

%  ASR: trusted candidates, or a strict or lenient TN check where they stand.
it_choose(asr, Ps, _, Prev, _, Seq, Os, Cands, Len, W) :-
    \+ it_mid_number(Prev, Seq),
    member(Len-C, Cands),
    length(Span, Len), append(Span, After, Os),
    (   C = t(W0) -> \+ it_lone_one(Span, W0), \+ it_ordinal_hour(Span, W0), it_restore_case(Span, W0, W)
    ;   it_asr_allowed(Span, C),
        it_restore_case(Span, C, W),
        (   it_verify(Ps, Prev, Span, After, W) -> true
        ;   it_run_words(Seq, _, Ls), length(SpanL, Len), append(SpanL, _, Ls),
            join_with(" ", SpanL, SpanChars), it_lenient(Ps, C, SpanChars)
        )
    ), !.

%  ASR-only proposals, trusted (t(W)): see the section comment above.
it_asr_core(Ls, Len, t(W)) :- it_asr_clock(Ls, Len, W).
it_asr_core(Ls, Len, t(W)) :- once(it_date(Ls, Len, W)).     % "1 вересня 1977 року"
it_asr_core(Ls, Len, t(W)) :-
    it_quantity(Ls, R1, Q, K), K \== digits, K \== int(1),   % "одну хвилину" stays
    R1 = [First|_],
    (   it_tail_form(First, _, _) -> it_tail(R1, R2, Q, K, W)
    ;   K = int(_), it_money_sub(R1, R2, Q, W)
    ),
    it_consumed(Ls, R2, Len).
it_asr_core(Ls, Len, t(Q)) :-                              % "одну тисячу штук", "сорок два"
    it_quantity(Ls, Rest, Q, int(_)), it_consumed(Ls, Rest, Len), Len >= 2,
    ( Rest = [] -> true ; Rest = [N|_], \+ it_tail_form(N, _, _) ).
it_asr_core([S|Ls], Len, t(Q)) :-                        % "плюс двадцять три" -> "+23"
    memberchk(S, ["плюс", "мінус"]),
    it_quantity([S|Ls], Rest, Q, K), K \== digits, \+ Q = [('-')|_],
    ( Rest = [] -> true ; Rest = [N|_], \+ it_number_word(N), \+ it_tail_form(N, _, _) ),
    it_consumed([S|Ls], Rest, Len).
it_asr_core([Noun|Ls], Len, t(W)) :-                     % "номер 0971234567"
    ( Noun = "номер" ; it_numbering_noun(Noun) ),
    it_quantity(Ls, Rest, Q, digits), Q = [_, _, _|_],
    append(Noun, [' '|Q], W),
    it_consumed([Noun|Ls], Rest, Len).
it_asr_core(Ls, Len, t(Q)) :-                              % phone numbers, codes
    it_quantity(Ls, Rest, Q, digits), Q = [_, _, _|_],
    it_consumed(Ls, Rest, Len).

%  "о дев'ятій тридцять", "о сімнадцятій сорок п'ять хвилин", "о восьмій ранку"
it_asr_clock([P|Ls], Len, W) :-
    memberchk(P, ["о", "об"]),
    phrase(hour_ordinal(H, loc_f), Ls, R1), H =< 24,
    ( R1 = ["годині"|R2] -> true ; R2 = R1 ),
    (   it_asr_minutes(M, R2, R3),
        ( R3 = [MW|R4], memberchk(MW, ["хвилин", "хвилина", "хвилини", "хвилині"]) -> true ; R4 = R3 ),
        it_hm(H, M, HM), append([P, " ", HM], W), Rest = R4
    ;   R2 = [D|Rest], memberchk(D, ["ранку", "вечора", "ночі", "дня"]),
        it_hm(H, 0, HM), append([P, " ", HM, " ", D], W)
    ;   Rest = R2, ( R2 = [] -> true ; R2 = [N|_], \+ it_number_word(N), \+ it_tail_form(N, _, _) ),
        it_hm(H, 0, HM), append([P, " ", HM], W)                  % "о десятій" -> "о 10:00"
    ),
    it_consumed([P|Ls], Rest, Len).

%  Minutes: "тридцять", "нуль п'ять", "нуль нуль".
it_asr_minutes(0) --> ["нуль", "нуль"].
it_asr_minutes(M) --> ["нуль"], [D], { it_digit_word(D, C), C \== '0', number_chars(M, [C]) }.
it_asr_minutes(M) --> cardinal(M, _, nom), { M >= 1, M =< 59 }, it_no_more_number.
it_no_more_number(S, S) :- \+ ( S = [N|_], it_number_word(N) ).

%  A clock time "H:MM" only after a preposition: without one, "дві години
%  тридцять хвилин" is a duration, written with words for the units.
it_asr_allowed([First|Ws], W) :-
    (   it_clock_text(W) -> lower(First, F), it_prep(F) ; true ),
    \+ it_lone_one([First|Ws], W),
    \+ it_ordinal_hour([First|Ws], W).

%  "сьома година ранку": "сьома" is an ordinal and also a case of "сім";
%  read as the ordinal, it stays a word.
it_ordinal_hour([P, F|Ws], W0) :-
    lower(P, PL), it_prep(PL), append(_, [' '|W], W0), !, it_ordinal_hour([F|Ws], W).
it_ordinal_hour([F|_], [D|W]) :-
    D @>= '0', D @=< '9', \+ append(_, [('-')|_], W),
    lower(F, L), phrase(ordinal(_, _), [L]), phrase(cardinal(_, _, _), [L]), !.

%  "одну хвилину", "одного разу": a lone "one" before a word stays a word.
it_lone_one([F|Ws], W) :-
    lower(F, L),
    (   it_prep(L) -> Ws = [N|_], lower(N, NL), append(_, [' ', '1', ' '|_], W)
    ;   NL = L, W = ['1', ' '|_]
    ),
    ( append("одн", _, NL) ; NL = "один" ), !.
it_clock_text(W) :- append(_, [(':'), A, B], W), A @>= '0', A @=< '9', B @>= '0', B @=< '9', \+ memberchk(' ', W).

%  Lenient check: TN's reading equals the spoken words up to word endings
%  and apostrophes, with number words compared by value; "і"/"та" may be
%  missing on either side.
it_lenient(Ps, W, Span) :-
    member(P, Ps), it_tn(P, W, Back),
    it_words(Back, BW), it_words(Span, SW),
    it_words_like(BW, SW), !.

it_words(Cs, Ws) :-
    lower(Cs, L), maplist(it_apos, L, L1),
    split_on(' ', L1, Ws0),
    findall(W, ( member(W0, Ws0), it_strip_punct(W0, W), W \== [] ), Ws).
it_no_apos([], []).
it_no_apos([C|Cs], W) :- ( C == '\'' -> W = W1 ; W = [C|W1] ), it_no_apos(Cs, W1).

it_strip_punct([], []).
it_strip_punct([C|Cs], W) :-
    ( memberchk(C, ".,!?;:«»\"()") -> W = W1 ; W = [C|W1] ), it_strip_punct(Cs, W1).

it_words_like([], []).
it_words_like([A|As], Bs) :- memberchk(A, ["і", "та"]), it_words_like(As, Bs).
it_words_like(As, [B|Bs]) :- memberchk(B, ["і", "та"]), it_words_like(As, Bs).
it_words_like([A|As], [B|Bs]) :- it_word_like(A, B), it_words_like(As, Bs).

it_word_like(A, A) :- !.
it_word_like(A, B) :-
    it_no_apos(A, A1), it_no_apos(B, B1), A1 == B1, !.
it_word_like(A, B) :-
    (   it_word_value(A, VA) -> it_word_value(B, VB), VA =:= VB
    ;   \+ it_word_value(B, _),
        it_common_prefix(A, B, N), length(A, LA), length(B, LB),
        N >= max(3, min(LA, LB) - 2)
    ).

it_word_value(W, V) :- phrase(cardinal(V, _, _), [W]), !.
it_word_value(W, V) :- phrase(ordinal(V, _), [W]), !.

it_common_prefix([X|Xs], [Y|Ys], N) :- X == Y, !, it_common_prefix(Xs, Ys, N0), N is N0 + 1.
it_common_prefix(_, _, 0).

%  The candidate in the whole sentence: what is decided on the left, the
%  spoken words on the right.
it_in_sentence(_, none, _, _, _, _) :- !.
it_in_sentence(Ps, In, Left, W, Len, Seq) :-
    it_drop(Len, Seq, Rest), it_seq_text(Rest, Right),
    append([Left, W, Right], Text),
    it_check_whole(Ps, Text, In).

%  The previous word was left as a number word that runs on into this one
%  ("дев'ятсот | сімнадцять"): starting a conversion here would cut a number.
it_mid_number([W-[W]|_], [w(_, L)|_]) :-
    lower(W, PL), ( phrase(cardinal(_, _, _), [PL, L]) ; phrase(ordinal(_, _), [PL, L]) ), !.

%  Proposals are built from lowercase words: words copied from the input get
%  their original spelling back, and a capital first letter is kept.
it_restore_case(Span, W0, W) :-
    split_on(' ', W0, Toks0),
    maplist(it_orig_word(Span), Toks0, Toks),
    join_with(" ", Toks, W1),
    Span = [O|_], it_keep_case(O, W1, W).

it_orig_word(Span, T, O) :- member(O, Span), lower(O, T), !.
it_orig_word(_, T, T).

it_keep_case([C|_], [L|Cs], [U|Cs]) :- upper_uk(C), upper_char(L, U), U \== L, !.
it_keep_case([C|_], [L|Cs], [U|Cs]) :- latin_upper(C), upper_char(L, U), U \== L, !.
it_keep_case(_, Cs, Cs).

%  A candidate passes if TN reads it back as the words it replaces: alone, or
%  with the previous chunk and the next word around it (TN looks at context:
%  "справа № 849/1796/16" reads the identifier, "№ 849/1796/16" alone does not).
it_verify(Ps, _, Span, _, W) :-
    join_with(" ", Span, SpanChars),
    it_check_whole(Ps, W, SpanChars), !.
it_verify(Ps, Prev, Span, After, W) :-
    it_prev_context(Prev, PW, PSpan),
    ( After = [N1, N2|_] -> NextW = [N1, N2] ; NextW = After ),
    ( PSpan \== [] ; NextW \== [] ), !,
    append([PSpan, Span, NextW], SpokenWords), join_with(" ", SpokenWords, Spoken),
    append(PW, [W|NextW], WrittenParts), join_with(" ", WrittenParts, Written),
    it_check_whole(Ps, Written, Spoken).

%  Up to three previous chunks, oldest first: written forms and spoken words.
it_prev_context(Prev, PW, PSpan) :-
    ( Prev = [A, B, C|_] -> Last = [C, B, A] ; reverse(Prev, Last) ),
    findall(X, member(X-_, Last), PW),
    findall(Ws, member(_-Ws, Last), Wss), append(Wss, PSpan).

%  All candidates, longest first; among equal lengths, in generator order.
it_cands(Ls, Cands) :-
    retractall(it_q_memo(_, _)),
    findall(K-(Len-W), ( it_cand(Ls, Len, W), it_cand_key(Len, W, K) ), KCs0),
    it_dedup(KCs0, [], KCs),
    keysort(KCs, Sorted),
    findall(C, member(_-C, Sorted), Cands).

%  Longest first; in ASR mode, among equally long ones, trusted proposals and
%  the trusted ones first ("номер 0971234567" before "номер 097123456 сім").
it_cand_key(Len, W, K) :-
    (   it_asr_mode -> ( W = t(_) -> T = 0 ; T = 1 ), N is -Len, K = N-T
    ;   K is -Len
    ).

it_dedup([], _, []).
it_dedup([K-C|T], Seen, Out) :-
    (   memberchk(C, Seen) -> Out = Out1 ; Out = [K-C|Out1] ),
    it_dedup(T, [C|Seen], Out1).

% ---------------------------------------------------------------------------
% Candidate generators: it_cand(+LowerWords, -Len, -Written)
% ---------------------------------------------------------------------------

it_cand(Ls, Len, W) :- it_asr_mode, it_asr_core(Ls, Len, W).
it_cand(Ls, Len, W) :- it_core(Ls, Len, W).
it_cand([P|Ls], Len, W) :-                               % preposition + candidate
    it_prep(P), ( it_asr_mode, it_asr_core(Ls, Len0, W0) ; it_core(Ls, Len0, W0) ),
    Len is Len0 + 1, it_prefix_cand(P, W0, W).

it_prefix_cand(P, t(W0), t(W)) :- !, append(P, [' '|W0], W).
it_prefix_cand(P, W0, W) :- append(P, [' '|W0], W).

it_core(Ls, Len, W) :- it_tn_core(Ls, Len, W).
it_core(Ls, Len, W) :- it_ipv4(Ls, Len, W).
it_core(Ls, Len, W) :- it_phone_groups(Ls, Len, W).
it_core(Ls, Len, W) :- it_plate(Ls, Len, W).
it_core(Ls, Len, W) :- it_card(Ls, Len, W).
it_core(Ls, Len, W) :- it_utc(Ls, Len, W).
it_core(Ls, Len, W) :- it_coordinate(Ls, Len, W).
it_core(Ls, Len, W) :- it_hour_quirk(Ls, Len, W).
it_core(Ls, Len, W) :- it_letters_number(Ls, Len, W).
it_core(Ls, Len, W) :- it_time_range(Ls, Len, W).
it_core(Ls, Len, W) :- it_ratio(Ls, Len, W).
it_core(Ls, Len, W) :- it_numbered_noun(Ls, Len, W).
it_core(Ls, Len, W) :- it_date(Ls, Len, W).
it_core(Ls, Len, W) :- it_clock_seconds(Ls, Len, W).
it_core(Ls, Len, W) :- it_range(Ls, Len, W).
it_core(Ls, Len, W) :- it_expression(Ls, Len, W).
it_core(Ls, Len, W) :- it_identifier(Ls, Len, W).
it_core(Ls, Len, W) :- it_quantity_phrase(Ls, Len, W).
it_core(Ls, Len, W) :- it_ordinal(Ls, Len, W).
it_core(Ls, Len, W) :- it_compound(Ls, Len, W).
it_core(Ls, Len, W) :- it_acronym(Ls, Len, W).
it_core(Ls, Len, W) :- it_latin_spelled(Ls, Len, W).
it_core(Ls, Len, W) :- it_cyrillic_spelled(Ls, Len, W).
it_core(Ls, Len, W) :- it_brand(Ls, Len, W).
it_core(Ls, Len, W) :- it_brand_number(Ls, Len, W).

it_prep(P) :- memberchk(P, ["з", "із", "зі", "зо", "у", "в", "на", "о", "об", "по", "при", "до", "від",
    "після", "перед", "між", "протягом", "близько", "понад", "біля", "для", "без", "через",
    "за", "про", "над", "під", "коло", "щодо", "серед", "навколо", "крім", "проти", "к"]).

it_consumed(Ls, Rest, Len) :- length(Ls, A), length(Rest, B), Len is A - B, Len > 0.

%  tn_core's meaning terms (spoken -> written).
it_tn_core(Ls, Len, W) :-
    phrase(spoken(T), Ls, Rest),
    \+ T = card(_),                                       % bare numbers: it_quantity
    it_consumed(Ls, Rest, Len),
    once(phrase(written(T), Toks)), join(Toks, W).

% ---- quantities -------------------------------------------------------------

%  q(Written, Kind): Kind = int(N) | dec | frac | digits
%  Memoized per position: many proposal grammars start with a quantity. The
%  key is the number of words left, which identifies the position within one
%  run of words; it_cands/2 clears the memo for every new position.
:- dynamic(it_q_memo/2).
it_quantity(Ls, Rest, Q, Kind) :-
    length(Ls, N),
    (   it_q_memo(N, Sols) -> true
    ;   findall(D-Q0-K0, ( it_quantity_(Ls, R0, Q0, K0), length(R0, RL), D is N - RL ), Sols0),
        it_dedup_list(Sols0, Sols),
        assertz(it_q_memo(N, Sols))
    ),
    member(D-Q-Kind, Sols), length(Pre, D), append(Pre, Rest, Ls).

it_dedup_list([], []).
it_dedup_list([X|Xs], [X|Ys]) :- it_exclude_eq(Xs, X, Zs), it_dedup_list(Zs, Ys).
it_exclude_eq([], _, []).
it_exclude_eq([Y|Ys], X, Zs) :- ( Y == X -> Zs = Zs1 ; Zs = [Y|Zs1] ), it_exclude_eq(Ys, X, Zs1).

it_quantity_(Ls, Rest, Q, Kind) :-
    Ls = [W|_],
    (   memberchk(W, ["мінус", "плюс"]) -> true
    ;   it_number_word(W) -> true
    ;   it_asr_mode, ( memberchk(W, ["півтора", "півтори", "пів"]) ; W = [C|_], it_digit_char(C) )
    ),
    phrase(it_q(Q, Kind), Ls, Rest),
    \+ ( Kind = int(_), it_continues(Ls, Rest) ).

%  The number goes on past Rest's first word ("тисяча двісті двадцять" before
%  "сьомої" is part of an ordinal): a cut there would not be a number.
it_continues(Ls, Rest) :-
    Rest = [Next|_],
    length(Ls, A), length(Rest, B), K is A - B, length(Num, K), append(Num, Rest, Ls),
    \+ ( Num = [S|_], memberchk(S, ["мінус", "плюс"]) ),
    append(Num, [Next], J),
    ( phrase(cardinal(_, _, _), J) ; phrase(ordinal(_, _), J) ), !.

it_q(Q, K) --> it_sign(S), it_q_unsigned(Q0, K), { it_signed(S, Q0, Q) }.

it_sign(minus) --> ["мінус"].
it_sign(plus) --> ["плюс"].
it_sign(none) --> [].

it_signed(none, Q, Q).
it_signed(minus, Q, ['−'|Q]).
it_signed(minus, Q, [('-')|Q]).
it_signed(plus, Q, [('+')|Q]).

it_q_unsigned(Q, K) --> { it_asr_mode }, it_q_asr(Q, K).
it_q_unsigned(Q, digits) --> it_digit_words(Ds), { Ds = [_, _|_], Q = Ds }.
it_q_unsigned(Q, dec) -->
    decimal(I, F, P, _), { number_chars(I, IC), number_chars(F, FC0), it_pad(FC0, P, FC) },
    ( { append(IC, [(',')|FC], Q) } ; { append(IC, [('.')|FC], Q) } ).
it_q_unsigned(Q, dec) -->                               % "один кома два три" (long fractions)
    cardinal(I, _, nom), ["кома"], it_digit_words(Ds),
    { number_chars(I, IC), append(IC, [(',')|Ds], Q) }.
it_q_unsigned(Q, frac) -->                              % "дві і три четвертих" -> "2 3/4"
    cardinal(I, _, _), ( ["і"] ; ["цілих", "і"] ), it_frac(F),
    { number_chars(I, IC), append(IC, [' '|F], Q) }.
it_q_unsigned(Q, frac) -->                              % "одна цілих і одна друга" -> "1½"
    cardinal(I, _, _), ["цілих", "і"], fraction(A, B, _), { it_vulgar(A, B, V) },
    { number_chars(I, IC), append(IC, [V], Q) }.
it_q_unsigned(Q, frac) --> it_frac(Q).
it_q_unsigned(Q, int(N)) -->                            % "сорок п'ять мільйонів" -> "45 млн"
    cardinal(N, _, _), { once(( member(S-A, [1000000000-"млрд", 1000000-"млн"]), N >= S, N mod S =:= 0 )), K is N // S, K >= 2, K < 1000,
                         number_chars(K, KC), append([KC, " ", A], Q) }.
it_q_unsigned(Q, int(N)) --> cardinal(N, _, _), { number_chars(N, Q) }.

%  ASR colloquial quantities.
it_q_asr(Q, int(N)) -->                                   % "5 тисяч", "5"
    [D], { D = [C|_], it_digit_char(C), maplist(it_digit_char, D), number_chars(N0, D) },
    ( it_scale(S) -> { N is N0 * S, number_chars(N, Q) } ; { N = N0, Q = D } ).
it_q_asr(Q, int(N)) -->                                   % "одну тисячу (двісті)"
    [O], { memberchk(O, ["одну", "одна", "один"]) }, it_scale(S),
    ( cardinal(R, _, _), { R < S } -> { N is S + R } ; { N = S } ),
    { number_chars(N, Q) }.
it_q_asr(Q, dec) -->                                      % "тридцять шість і шість градусів"
    cardinal(I, _, _), ["і"], cardinal(F, _, _), { F >= 1, F =< 9 },
    it_look_degree,
    { number_chars(I, IC), number_chars(F, FC), append(IC, [(',')|FC], Q) }.
it_q_asr(Q, Digits) -->                                   % "нуль шістдесят сім сто двадцять три ..."
    ["нуль"], it_phone_chunks(Cs), { append([['0']|Cs], Q), length(Q, L), L >= 7, Digits = digits }.

it_q_asr(Q, K) --> ( ["півтора"] ; ["півтори"] ),
    (   it_scale(S) -> { N is S + S // 2, number_chars(N, Q), K = int(N) }
    ;   it_not_time_next, { Q = "1,5", K = dec }
    ).
it_q_asr(Q, int(N)) --> ["пів"], it_scale(S), { N is S // 2, number_chars(N, Q) }.
it_q_asr(Q, dec) --> ["пів"], it_not_time_next, { Q = "0,5" }.
it_q_asr(Q, K) --> cardinal(I, _, _), ["з", "половиною"],
    (   it_scale(S) -> { N is I*S + S // 2, number_chars(N, Q), K = int(N) }
    ;   { number_chars(I, IC), append(IC, ",5", Q), K = dec }
    ).
it_q_asr(Q, dec) -->                                      % "три цілих п'ять десятих"
    cardinal(I, _, _), [CW], { memberchk(CW, ["цілих", "ціла", "цілої", "цілу"]) },
    cardinal(F, _, _), [PW], { it_dec_places(PW, P) },
    { number_chars(I, IC), number_chars(F, FC0), length(FC0, FL), FL =< P, it_pad(FC0, P, FC),
      append(IC, [(',')|FC], Q) }.

it_look_degree(S, S) :- S = [W|_], append("градус", _, W).
it_phone_chunks([C|Cs]) -->
    it_phone_chunk(C), ( it_phone_chunks(Cs) -> [] ; { Cs = [] } ).
it_phone_chunk(C) --> ["нуль"], !, { C = ['0'] }.
it_phone_chunk(C) --> cardinal(N, _, nom), { N >= 1, N =< 999, number_chars(N, C0) },
    { ( N >= 10, N < 100 -> true ; N >= 100 -> true ; true ), C = C0 }.
it_not_time_next(S, S) :- \+ ( S = [W|_], it_time_word(W) ).
it_digit_char(C) :- C @>= '0', C @=< '9'.
it_scale(1000) --> [W], { memberchk(W, ["тисячі", "тисяч", "тисяча", "тисячу"]) }.
it_scale(1000000) --> [W], { memberchk(W, ["мільйона", "мільйони", "мільйонів", "мільйон"]) }.
it_scale(1000000000) --> [W], { memberchk(W, ["мільярда", "мільярди", "мільярдів", "мільярд"]) }.
it_dec_places(W, P) :-
    memberchk(W-P, ["десятих"-1, "десята"-1, "десятої"-1, "сотих"-2, "сота"-2, "сотої"-2,
                    "тисячних"-3, "тисячна"-3, "десятитисячних"-4, "стотисячних"-5, "мільйонних"-6]).

it_vulgar(1, 2, '½'). it_vulgar(1, 3, '⅓'). it_vulgar(2, 3, '⅔'). it_vulgar(1, 4, '¼').
it_vulgar(3, 4, '¾'). it_vulgar(1, 5, '⅕'). it_vulgar(1, 8, '⅛').

it_frac(Q) --> fraction(A, B, _), { number_chars(A, AC), number_chars(B, BC), append(AC, [('/')|BC], Q) }.

it_digit_words([D|Ds]) --> [W], { it_digit_word(W, D) }, ( it_digit_words(Ds) ; { Ds = [] } ).
it_digit_word(W, D) :- memberchk(W-D, ["нуль"-'0', "один"-'1', "два"-'2', "три"-'3', "чотири"-'4',
    "п'ять"-'5', "шість"-'6', "сім"-'7', "вісім"-'8', "дев'ять"-'9']).

it_pad(Cs, N, Out) :- length(Cs, L), ( L >= N -> Out = Cs ; it_pad(['0'|Cs], N, Out) ).

%  A quantity and what follows it.
it_quantity_phrase(Ls, Len, W) :-
    it_quantity(Ls, R1, Q, Kind),
    (   it_tail(R1, R2, Q, Kind, W)
    ;   R2 = R1, it_bare_ok(Ls, R1, Kind), W = Q
    ),
    it_consumed(Ls, R2, Len).

%  A lone number word below ten stays a word.
it_bare_ok(Ls, R1, Kind) :-
    (   Kind = int(N), N < 10, it_consumed(Ls, R1, 1) -> fail ; true ).

it_tail(R1, R2, Q, _, W) :-                               % unit, currency, ...
    R1 = [First|_], it_tail_form(First, Words, What),
    append(Words, R2, R1),
    (   it_asr_mode, What = unit(_), it_time_word(First)
    ->  join_with(" ", Words, WT), append(Q, [' '|WT], W)    % "40 хвилин"
    ;   it_tail_written(What, Q, W)
    ).

it_tail(R1, R2, Q, Kind, W) :-                            % money with sub-units
    Kind = int(_), it_money_sub(R1, R2, Q, W).
it_tail([Word|R2], R2, Q, Kind, W) :-                     % any other word, kept
    Kind \== digits,
    \+ it_number_word(Word), \+ it_prep(Word), \+ it_stop_word(Word),
    \+ it_letters_start([Word|R2]),
    append(Q, [' '|Word], W).

it_time_word(W) :-
    (   W = "літ" -> true
    ;   member(S, ["секунд", "хвилин", "годин", "доб", "діб", "дн", "день", "тиж", "місяц", "рок", "рік"]),
        append(S, _, W), !
    ).

%  The words start an acronym's expansion or a spelled Latin sequence.
it_letters_start([W|Ws]) :- it_acr(W, Words, _), append(Words, _, [W|Ws]), !.
it_letters_start([W, V|_]) :- it_latin(W, _), it_latin(V, _), !.

%  Memoized for the duration of one itn_chars/3 call: parsing a word as an
%  ordinal is slow, and the same words are asked about many times.
:- dynamic(it_nw_memo/2).
it_number_word(W) :-
    (   it_nw_memo(W, B) -> true
    ;   ( ( phrase(cardinal(_, _, _), [W]) ; phrase(ordinal(_, _), [W]) ) -> B = true ; B = false ),
        assertz(it_nw_memo(W, B))
    ),
    B == true.
it_stop_word(W) :- memberchk(W, ["і", "й", "та", "а", "або", "чи", "плюс", "мінус", "дорівнює",
    "слеш", "крапка", "дефіс", "до", "від", "цілих", "поділити", "помножити"]).

it_tail_written(unit(K), Q, W) :-
    atom_chars(K, KC), ( KC = ['°'|_], it_asr_mode -> append(Q, KC, W) ; append(Q, [' '|KC], W) ).
it_tail_written(fin(Code), Q, W) :- atom_chars(Code, CC), append(Q, [' '|CC], W).
it_tail_written(pct, Q, W) :- ( append(Q, "%", W) ; append(Q, " %", W) ).
it_tail_written(permille, Q, W) :- append(Q, "‰", W).
it_tail_written(temp(S), Q, W) :- ( append(Q, [' '|S], W) ; append(Q, S, W) ).
it_tail_written(cur(Code), Q, W) :- it_currency_written(Code, Q, W).

it_currency_written('UAH', Q, W) :- !, ( append(Q, " грн", W) ; append(Q, " ₴", W) ).
it_currency_written(Code, Q, W) :-
    currency(Code, Sym, _, _, _, _, _, _, _, _, _, _, _),
    (   Sym \== [], \+ ( Q = [S|_], memberchk(S, "-−+") ), append(Sym, Q, W)
    ;   Sym \== [], Q = [S|Q1], memberchk(S, "-−+"), append([[S], Sym, Q1], W)
    ;   atom_chars(Code, CC), append(Q, [' '|CC], W)
    ;   Sym \== [], append(Q, [' '|Sym], W)
    ).

%  "тисяча двісті тридцять чотири долари п'ятдесят шість центів" -> "1234,56 USD"
it_money_sub(R1, R2, Q, W) :-
    R1 = [First|_], it_tail_form(First, Words, cur(Code)),
    append(Words, R3, R1),
    phrase(cardinal(S, _, _), R3, R4), R4 = [SW|R2],
    currency(Code, Sym, _, _, _, _, _, SO, SF, SM, _, _, MinorA),
    memberchk(SW, [SO, SF, SM]),
    atom_chars(MinorA, MC), number_chars(Minor, MC),
    number_chars(S, SC0), length(SC0, SL), SL =< Minor, it_pad(SC0, Minor, SC),
    (   Code == 'UAH' -> append(Q, [(',')|SC], A), append(A, " грн", W)
    ;   atom_chars(Code, CC), append(Q, [(',')|SC], A), append(A, [' '|CC], W)
    ;   Sym \== [], append(Q, [('.')|SC], A), append(Sym, A, W)
    ).

% ---- ranges -----------------------------------------------------------------

it_range(Ls, Len, W) :-
    Ls = ["від"|L1],
    it_quantity(L1, ["до"|L2], Q1, K1), K1 \== digits,
    it_quantity(L2, L3, Q2, K2),
    it_range_tail(L3, L4, Q1, Q2, K2, W),
    it_consumed(Ls, L4, Len).
it_range(Ls, Len, W) :-                                   % compact: "п'ять сім кілограмів"
    it_quantity(Ls, L2, Q1, int(A)), L2 \== Ls,
    it_quantity(L2, L3, Q2, int(B)), A < B,
    \+ it_mergeable(Ls, L2),
    L3 = [First|_], it_tail_form(First, _, _),
    it_tail(L3, L4, "", int(2), Tail0), Tail0 = [' '|_],
    append(Q1, ['–'|Q2], QQ), append(QQ, Tail0, W),
    it_consumed(Ls, L4, Len).

%  The words of the first number and the next word read as one number:
%  "двадцять дев'ять тисяч" is 29000, not 20–9000.
it_mergeable(Ls, L2) :-
    L2 = [Next|_], append(First, L2, Ls), append(First, [Next], Joint),
    phrase(cardinal(_, _, _), Joint), !.

it_range_tail(L3, L4, Q1, Q2, K2, W) :-
    (   append(Q1, ['–'|Q2], QQ)
    ;   append(["від ", Q1, " до ", Q2], QQ)
    ),
    (   it_tail(L3, L4, QQ, K2, W)
    ;   L4 = L3, W = QQ
    ).

% ---- arithmetic -------------------------------------------------------------

it_expression(Ls, Len, W) :-
    it_quantity(Ls, R1, Q1, _),
    it_ops(R1, R2, Parts), Parts = [_|_],
    append([Q1|Parts], W),
    it_consumed(Ls, R2, Len).

it_ops(R1, R3, [Op|[Q|Ps]]) :-
    it_op(R1, Ra, Op), it_quantity(Ra, R2, Q0, K),
    (   it_ops(R2, R3, Ps) -> Q = Q0
    ;   Ps = [],
        (   R2 = [First|_], it_tail_form(First, _, What), What \= cur(_),
            it_tail(R2, R3, Q0, K, Q)
        ;   R3 = R2, Q = Q0
        )
    ).

it_op(["плюс", "мінус"|R], R, " ± ").
it_op(["більше", "або", "дорівнює"|R], R, " ≥ ").
it_op(["менше", "або", "дорівнює"|R], R, " ≤ ").
it_op(["не", "дорівнює"|R], R, " ≠ ").
it_op(["більше"|R], R, " > ").
it_op(["менше"|R], R, " < ").
it_op(["плюс"|R], R, " + ").
it_op(["мінус"|R], R, " - ").
it_op(["дорівнює"|R], R, " = ").
it_op(["помножити", "на"|R], R, " × ").
it_op(["поділити", "на"|R], R, " ÷ ").
it_op(["у", "степені"|R], R, "^").
it_op(["в", "степені"|R], R, "^").

% ---- identifiers --------------------------------------------------------------

it_identifier(["номер"|Ls], Len, W) :-
    it_id_chain(Ls, Rest, Id), it_consumed(["номер"|Ls], Rest, Len),
    ( append("№ ", Id, W) ; append("номер ", Id, W) ).
it_identifier(Ls, Len, W) :-
    it_id_chain(Ls, Rest, W), it_has_sep(W), it_consumed(Ls, Rest, Len).

it_id_chain(Ls, Rest, Id) :-
    it_id_item(Ls, R1, I1),
    (   it_id_sep(R1, R2, S), it_id_chain(R2, Rest, Id1) -> append(I1, [S|Id1], Id)
    ;   Rest = R1, Id = I1
    ).

it_id_item(Ls, Rest, I) :- it_quantity(Ls, Rest, I, K), K \== frac, K \== dec.
it_id_item(Ls, Rest, I) :-                                % "ві шість" -> "v6"
    it_latin_names(Ls, R1, Cs), Cs = [_|_], maplist(lower_char, Cs, Lc),
    (   it_quantity(R1, Rest, Q, int(_)) -> append(Lc, Q, I) ; Rest = R1, I = Lc ).

it_id_sep(["слеш"|R], R, ('/')).
it_id_sep(["крапка"|R], R, ('.')).
it_id_sep(["дефіс"|R], R, ('-')).
it_id_sep(["двокрапка"|R], R, (':')).

it_has_sep(W) :- member(C, W), memberchk(C, "/.-:"), !.

% ---- time and dates -----------------------------------------------------------

%  "двадцять одна година п'ятдесят сім хвилин двадцять три секунди" -> "21:57:23"
it_clock_seconds(Ls, Len, W) :-
    phrase(( cardinal(H, f, nom), [HW], cardinal(M, f, nom), [MW], cardinal(S, f, nom), [SW] ),
           Ls, Rest),
    memberchk(HW, ["година", "години", "годин"]), memberchk(MW, ["хвилина", "хвилини", "хвилин"]),
    memberchk(SW, ["секунда", "секунди", "секунд"]),
    H =< 23, M =< 59, S =< 59,
    number_chars(H, HC), it_two(M, MC), it_two(S, SC),
    append([HC, ":", MC, ":", SC], W),
    it_consumed(Ls, Rest, Len).

it_two(N, Cs) :- number_chars(N, C0), it_pad(C0, 2, Cs).

%  "першого вересня тисяча дев'ятсот сімдесят сьомого року"
it_date(Ls, Len, W) :-
    phrase(( ordinal(D, F), [MW] ), Ls, R1),
    memberchk(F, [nom_n, gen]), D >= 1, D =< 31, month(M, MW),
    number_chars(D, DC), it_two(D, DD), it_two(M, MM),
    (   phrase(( ordinal(Y, gen), ["року"] ), R1, Rest), Y >= 1
    ->  number_chars(Y, YC),
        (   it_asr_mode
        ->  ( append([DC, " ", MW, " ", YC, " року"], W) ; append([DD, ".", MM, ".", YC], W) )
        ;   ( append([DD, ".", MM, ".", YC], W) ; append([DC, " ", MW, " ", YC, " року"], W) )
        )
    ;   Rest = R1, append([DC, " ", MW], W)
    ),
    it_consumed(Ls, Rest, Len).

% ---- ordinals and compounds ---------------------------------------------------

%  "тисяча вісімдесят п'ята" -> "1085-а"; below ten only with a noun (tn_core).
it_ordinal(Ls, Len, W) :-
    phrase(ordinal(N, F), Ls, Rest), N >= 10,
    it_ord_suffix(F, S), number_chars(N, NC), append(NC, [('-')|S], W),
    it_consumed(Ls, Rest, Len).

%  Short and long suffixes: 5-й / 5-ий, 614-ю / 614-ою, 1818-м / 1818-им.
it_ord_suffix(F, S) :- ord_suffix(F, S).
it_ord_suffix(F, S) :- memberchk(F-S, [nom_m-"ий", nom_m-"ій", gen-"ого", dat-"ому", loc-"ому",
    ins-"им", ins_f-"ою", gen_f-"ої", dat_f-"ій", nom_n-"те", nom_pl-"ті", pl-"их", acc_f-"ту"]).

%  "п'ятнадцятирічний" -> "15-річний"
it_compound([Word|_], 1, W) :-
    it_comp_prefix(P, N),
    append(P, Tail, Word), it_comp_root(Root), append(Root, _, Tail),
    \+ it_number_word(Word),
    \+ ( N =:= 100, append("літт", _, Tail) ),                   % "століття" is "century", not "100-ліття"
    number_chars(N, NC), append(NC, [('-')|Tail], W).

it_comp_root(R) :- member(R, ["річн", "річч", "літн", "літт", "денн", "тижнев", "місячн", "годинн",
    "хвилинн", "секундн", "кімнатн", "поверхов", "відсотков", "кратн", "значн", "градусн",
    "метров", "кілометров", "тонн", "разов", "місн", "томн", "серійн", "голосн", "колісн",
    "ярусн", "рядков", "бальн", "зірков", "дверн", "осібн", "сторонн", "мовн", "складов",
    "літров", "тисячн", "мільйонн", "кутн", "гранн", "ступінчаст", "канальн", "ядерн", "бітн",
    "байтн", "розрядн", "шаров", "фазн", "векторн", "палубн", "моторн", "місцев", "футов",
    "сантиметров", "міліметров", "кілограмов", "грамов", "відсотк", "хвилинк", "серійн"]).

% ---- addresses, ratios, numbered nouns -----------------------------------------

%  "(ай пі) сто дев'яносто два сто шістдесят вісім один один (порт N | префікс N)"
it_ipv4(Ls, Len, W) :-
    ( Ls = ["ай", "пі", "ай", "пі"|L1], P0 = "IP " ; Ls = ["ай", "пі"|L1], P0 = [] ; L1 = Ls, P0 = [] ),
    it_octet(L1, L2, A), it_octet(L2, L3, B), it_octet(L3, L4, C), it_octet(L4, L5, D),
    append([P0, A, ".", B, ".", C, ".", D], IP),
    (   L5 = ["префікс"|L6], phrase(cardinal(P, _, nom), L6, Rest), P =< 32
    ->  number_chars(P, PC), append(IP, [('/')|PC], W)
    ;   L5 = ["порт"|L6], phrase(cardinal(P, _, nom), L6, Rest)
    ->  number_chars(P, PC), append(IP, [(':')|PC], W)
    ;   Rest = L5, W = IP
    ),
    it_consumed(Ls, Rest, Len).

%  "плюс триста вісімдесят дев'яносто три вісімсот шістдесят два ..." ->
%  "+380 93 862 79 77": number groups read one by one.
it_phone_groups(["плюс"|Ls], Len, W) :-
    it_groups(Ls, Rest, Gs), Gs = [_, _, _|_],
    join_with(" ", Gs, G), W = [('+')|G],
    it_consumed(["плюс"|Ls], Rest, Len).

it_groups(Ls, Rest, [G|Gs]) :-
    phrase(cardinal(N, _, nom), Ls, R1), N >= 10, N < 1000, \+ it_continues(Ls, R1), !,
    number_chars(N, G),
    ( it_groups(R1, Rest, Gs) -> true ; Rest = R1, Gs = [] ).

it_octet(Ls, Rest, Cs) :- phrase(cardinal(N, _, nom), Ls, Rest), N =< 255, !, number_chars(N, Cs).

%  "від десятої години тридцяти хвилин до дванадцятої години сорока п'яти хвилин"
it_time_range(Ls, Len, W) :-
    phrase(( ["від"], it_hm_gen(H1, M1), ["до"], it_hm_gen(H2, M2) ), Ls, Rest),
    it_hm(H1, M1, A), it_hm(H2, M2, B), append(A, ['–'|B], W),
    it_consumed(Ls, Rest, Len).
%  Hour and minutes in the genitive, minutes in either noun form (the crate
%  says "сорока однієї хвилин").
it_hm_gen(H, M) --> hour_ordinal(H, gen_f), ["години"],
    (   cardinal(M, _, gen), [MW], { memberchk(MW, ["хвилин", "хвилини"]), M > 0 }
    ;   { M = 0 }
    ).
it_hm(H, M, Cs) :- number_chars(H, HC), it_two(M, MC), append(HC, [(':')|MC], Cs).

%  "десять до п'яти" -> "10:5" (the crate reads a:b as a ratio)
it_ratio(Ls, Len, W) :-
    phrase(( cardinal(A, _, nom), ["до"], cardinal(B, _, gen) ), Ls, Rest),
    number_chars(A, AC), number_chars(B, BC), append(AC, [(':')|BC], W),
    it_consumed(Ls, Rest, Len).

%  "квартира сім", "розділ сорок", "версії чотири": a number after a noun that
%  numbers things is written in digits even below ten.
it_numbered_noun([Noun|Ls], Len, W) :-
    it_numbering_noun(Noun),
    (   it_id_chain(Ls, Rest, Q), it_has_sep(Q)
    ;   it_quantity(Ls, Rest, Q, K), K \== frac
    ),
    append(Noun, [' '|Q], W),
    it_consumed([Noun|Ls], Rest, Len).

it_numbering_noun(W) :- memberchk(W, ["будинок", "будинку", "квартира", "квартири", "квартирі",
    "кімната", "кімнати", "кімнаті", "корпус", "корпусу", "під'їзд", "поверх", "розділ", "розділу",
    "розділі", "вірш", "глава", "глави", "главі", "частина", "частини", "частині", "стаття",
    "статті", "статтею", "пункт", "пункту", "пункті", "підпункт", "таблиця", "таблиці", "рисунок",
    "рисунку", "малюнок", "додаток", "додатку", "том", "тому", "версія", "версії", "сторінка",
    "сторінки", "сторінці", "рядок", "рядку", "крок", "етап", "рівень", "клас", "класу", "група",
    "групи", "курс", "канал", "платформа", "колія", "рейс", "маршрут", "автобус", "трамвай",
    "тролейбус", "палата", "кабінет", "аудиторія", "офіс", "секція", "сектор", "ряд", "лот",
    "варіант", "завдання", "питання", "слайд", "сезон", "серія", "епізод", "випуск", "номер",
    "пайтон", "айфон", "windows", "віндовс", "андроїд", "дільниця", "округ", "палац", "зал",
    "термінал", "гейт", "вихід", "вагон", "купе", "лінія", "блок", "модуль", "абзац", "речення"]).

%  "номерний знак а а два шість два сім ка ве" -> "АА 2627 КВ" (TN adds the words)
it_plate(Ls, Len, W) :-
    Ls = ["номерний", "знак"|L1],
    it_uk_names(L1, L2, A), A = [_, _],
    it_digit_words(Ds, L2, L3), Ds = [_, _, _, _],
    it_uk_names(L3, Rest, B), B = [_, _],
    append([A, " ", Ds, " ", B], W),
    it_consumed(Ls, Rest, Len).

%  "один нуль чотири два зірочки зірочки три дев'ять три два" -> "1042 **** **** 3932"
it_card(Ls, Len, W) :-
    it_quantity(Ls, ["зірочки", "зірочки"|L2], A, K1), K1 \== frac,
    it_quantity(L2, Rest, B, K2), K2 \== frac,
    append([A, " **** **** ", B], W),
    it_consumed(Ls, Rest, Len).

%  "за всесвітнім координованим часом плюс одинадцять годин" -> "UTC+11"
it_utc(Ls, Len, W) :-
    Ls = ["за", "всесвітнім", "координованим", "часом"|L1],
    (   L1 = [SW|L2], memberchk(SW-S, ["плюс"-('+'), "мінус"-('-')]),
        phrase(cardinal(N, _, nom), L2, [HW|Rest]), memberchk(HW, ["година", "години", "годин"])
    ->  number_chars(N, NC), append("UTC", [S|NC], W)
    ;   Rest = L1, W = "UTC"
    ),
    it_consumed(Ls, Rest, Len).

%  "двадцять п'ять цілих і вісім тисяч двісті дев'ять десятитисячних градуса
%  північної широти" -> "25.8209 N"; with minutes and seconds -> 72°30′30″ N
it_coordinate(Ls, Len, W) :-
    it_quantity(Ls, [Deg|L2], Q, K), memberchk(K, [dec, int(_)]),
    memberchk(Deg, ["градус", "градуси", "градусів", "градуса"]),
    (   it_hemisphere(L2, Rest, H)
    ->  maplist(it_dot, Q, QD), append([QD, " ", [H]], W)
    ;   phrase(( cardinal(M, _, nom), [MW], cardinal(S, _, nom), [SW] ), L2, L3),
        memberchk(MW, ["хвилина", "хвилини", "хвилин"]), memberchk(SW, ["секунда", "секунди", "секунд"]),
        it_hemisphere(L3, Rest, H),
        number_chars(M, MC), number_chars(S, SC),
        append([Q, "°", MC, "′", SC, "″ ", [H]], W)
    ),
    it_consumed(Ls, Rest, Len).

it_hemisphere(["північної", "широти"|R], R, 'N').
it_hemisphere(["південної", "широти"|R], R, 'S').
it_hemisphere(["східної", "довготи"|R], R, 'E').
it_hemisphere(["західної", "довготи"|R], R, 'W').
it_dot(C, D) :- ( C == (',') -> D = ('.') ; D = C ).

%  The crate reads "о 7-й" as "о сьома година".
it_hour_quirk([P|Ls], Len, W) :-
    memberchk(P, ["о", "об"]),
    phrase(( ordinal(N, nom_f), ["година"] ), Ls, Rest), N >= 1, N =< 24,
    number_chars(N, NC), append([P, " ", NC, "-й"], W),
    it_consumed([P|Ls], Rest, Len).

%  "п'ять джі" -> "5G", "ка ве один дев'ять вісім ..." -> "КВ 198716"
it_letters_number(Ls, Len, W) :-
    phrase(cardinal(N, _, nom), Ls, L1), N < 100,
    it_latin_names(L1, Rest, Cs), Cs = [_],
    number_chars(N, NC), append(NC, Cs, W),
    it_consumed(Ls, Rest, Len).
it_letters_number(Ls, Len, W) :-
    ( it_uk_names(Ls, L1, Cs) ; it_latin_names(Ls, L1, Cs) ), Cs = [_, _|_],
    it_digit_words(Ds, L1, Rest), Ds = [_, _|_],
    ( append([Cs, " ", Ds], W) ; append(Cs, Ds, W) ),
    it_consumed(Ls, Rest, Len).

% ---- letters ------------------------------------------------------------------

it_acronym(Ls, Len, W) :-
    Ls = [First|_], it_acr(First, Words, W),
    append(Words, _, Ls), length(Words, Len).

it_latin_spelled(Ls, Len, W) :-
    Ls = [First|_], First \== "і",                         % "і" is the conjunction
    it_latin_names(Ls, Rest, W), W = [_, _|_],
    it_consumed(Ls, Rest, Len).

%  "пайтон" -> "Python", "гугл" -> "Google" (brands.tsv, read backwards)
it_brand(Ls, Len, W) :-
    Ls = [First|_], it_brand_form(First, Words, W),
    append(Words, _, Ls), length(Words, Len).

%  "пайтон три крапка вісім" -> "Python 3.8"
it_brand_number(Ls, Len, W) :-
    it_brand(Ls, BL, B), length(BW, BL), append(BW, L1, Ls),
    (   it_id_chain(L1, Rest, Q), it_has_sep(Q)
    ;   it_quantity(L1, Rest, Q, K), K \== frac
    ),
    append(B, [' '|Q], W),
    it_consumed(Ls, Rest, Len).

it_cyrillic_spelled(Ls, Len, W) :-
    it_uk_names(Ls, Rest, W), W = [_, _|_],
    \+ ( Ls = [F|_], it_common_word(F) ),
    \+ ( append(Used, Rest, Ls), maplist(it_common_word, Used) ),
    it_consumed(Ls, Rest, Len).

it_common_word(W) :- memberchk(W, ["а", "і", "о", "у", "е", "и", "я", "ю", "є", "ї", "де", "те", "же", "ще"]).

it_uk_names([N|Ls], Rest, [C|Cs]) :-
    it_uk(N, C), !,
    ( it_uk_names(Ls, Rest, Cs) -> true ; Rest = Ls, Cs = [] ).

it_latin_names([N|Ls], Rest, [C|Cs]) :-
    it_latin(N, C), !,
    ( it_latin_names(Ls, Rest, Cs) -> true ; Rest = Ls, Cs = [] ).

% ---------------------------------------------------------------------------
% Lexicon indexes for the proposals
% ---------------------------------------------------------------------------

:- dynamic(it_index_built/0).
:- dynamic(it_tail_form/3).      % FirstWord, Words, unit(K)|cur(Code)|fin(Code)|pct|permille|temp(S)
:- dynamic(it_acr/3).            % FirstWord, Words, Acronym
:- dynamic(it_latin/2).          % Name, Letter
:- dynamic(it_uk/2).             % Name, Cyrillic letter
:- dynamic(it_brand_form/3).     % FirstWord, Words, Latin
:- dynamic(it_comp_prefix/2).    % Prefix, N

it_ensure_index :- ( it_index_built -> true ; it_build_index ).

it_build_index :-
    retractall(it_tail_form(_, _, _)), retractall(it_acr(_, _, _)),
    retractall(it_latin(_, _)), retractall(it_comp_prefix(_, _)), retractall(it_uk(_, _)),
    retractall(it_brand_form(_, _, _)),
    forall(brand(Latin, Reading), it_add_brand(Reading, Latin)),
    forall(( uk_letter_name(C, Name), \+ memberchk(' ', Name) ), assertz(it_uk(Name, C))),
    forall(( unit(K, O, F, M, D, _), member(Form, [O, F, M, D]) ), it_add_tail(Form, unit(K))),
    forall(( currency(Code, _, _, O, F, M, _, _, _, _, _, _, _), member(Form, [O, F, M]) ),
           it_add_tail(Form, cur(Code))),
    forall(( finance_unit(Code, O, F, M, D, _), member(Form, [O, F, M, D]) ), it_add_tail(Form, fin(Code))),
    forall(member(Form, ["відсоток", "відсотки", "відсотків", "відсотка"]), it_add_tail(Form, pct)),
    it_add_tail("проміле", permille),
    forall(( member(Deg, ["градус", "градуси", "градусів", "градуса"]),
             member(Sc-S, ["Цельсія"-"°C", "Фаренгейта"-"°F", "Кельвіна"-"K"]) ),
           ( append(Deg, [' '|Sc], Form), it_add_tail(Form, temp(S)) )),
    forall(acronym(A, E), it_add_acr(E, A)),
    forall(latin_letter_name(C, Name), ( it_latin(Name, _) -> true ; assertz(it_latin(Name, C)) )),
    forall(( between(2, 100, N) ; member(N, [200, 300, 400, 500, 600, 700, 800, 900, 1000]) ),
           ( compound_prefix(N, P) -> assertz(it_comp_prefix(P, N)) ; true )),
    assertz(it_index_built).

it_add_tail(Form, What) :-                                   % every key, in file order
    lower(Form, L), split_on(' ', L, Words), Words = [First|_],
    (   it_tail_form(First, Words, What) -> true
    ;   assertz(it_tail_form(First, Words, What))
    ).

it_add_brand(Reading, Latin) :-
    lower(Reading, L), split_on(' ', L, Words), Words = [First|_],
    ( Latin = [C|Cs], lower_char(C, C), upper_char(C, U) -> W = [U|Cs] ; W = Latin ),
    (   it_brand_form(First, Words, _) -> true ; assertz(it_brand_form(First, Words, W)) ).

it_add_acr(E, A) :-
    lower(E, L), split_on(' ', L, Words), Words = [First, _|_],
    (   it_acr(First, Words, _) -> true ; assertz(it_acr(First, Words, A)) ).
